import Accelerate
import AVFoundation
import CoreMedia
import Foundation

/// Offline DSP audio polish (high-pass rumble removal, speech presence, soft noise gate,
/// RMS loudness normalization, and dual-track auto-ducking) with video passthrough.
public enum AudioEnhancer {
    /// Returns a video-passthrough copy with enhanced AAC audio when `style` requests
    /// `voiceIsolation` or `loudnessNormalize`.
    public static func processVideoPreservingTrack(
        input: URL,
        style: AudioStyle,
        to output: URL
    ) async throws {
        let asset = AVURLAsset(url: input)
        let videoTrack = try await asset.loadTracks(withMediaType: .video).first
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else {
            try? FileManager.default.removeItem(at: output)
            try FileManager.default.copyItem(at: input, to: output)
            return
        }

        try? FileManager.default.removeItem(at: output)
        let fileType: AVFileType = output.pathExtension.lowercased() == "m4a" ? .m4a : .mp4
        let writer = try AVAssetWriter(outputURL: output, fileType: fileType)

        let reader = try AVAssetReader(asset: asset)

        var videoOutput: AVAssetReaderTrackOutput?
        var videoInput: AVAssetWriterInput?
        if let videoTrack {
            let hint = try await videoTrack.load(.formatDescriptions).first
            let transform = try await videoTrack.load(.preferredTransform)
            let vOut = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
            vOut.alwaysCopiesSampleData = false
            let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: hint)
            vIn.transform = transform
            guard reader.canAdd(vOut), writer.canAdd(vIn) else {
                throw MediaProcessor.ProcessingError.cannotAdd
            }
            reader.add(vOut)
            writer.add(vIn)
            videoOutput = vOut
            videoInput = vIn
        }

        let floatSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: AudioFormat.sampleRate,
            AVNumberOfChannelsKey: AudioFormat.channels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let audioOutput = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: floatSettings)
        audioOutput.alwaysCopiesSampleData = false
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: AudioFormat.aacSettings)
        guard reader.canAdd(audioOutput), writer.canAdd(audioInput) else {
            throw MediaProcessor.ProcessingError.cannotAdd
        }
        reader.add(audioOutput)
        writer.add(audioInput)

        // Pre-pass: measure average speech RMS when loudness normalization is requested.
        let targetGain = style.loudnessNormalize
            ? try await measureNormalizationGain(url: input)
            : 1.0

        guard reader.startReading(), writer.startWriting() else {
            throw MediaProcessor.ProcessingError.failed(reader.error ?? writer.error)
        }
        writer.startSession(atSourceTime: .zero)

        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                if let vOut = videoOutput, let vIn = videoInput {
                    let box = UncheckedSendable((vOut, vIn))
                    group.addTask {
                        await Self.pumpPassthrough(from: box.value.0, to: box.value.1, label: "audioenh.video")
                    }
                }
                let aBox = UncheckedSendable((audioOutput, audioInput))
                group.addTask {
                    try await Self.pumpEnhancedAudio(
                        from: aBox.value.0,
                        to: aBox.value.1,
                        voiceIsolation: style.voiceIsolation,
                        gain: targetGain
                    )
                }
                try await group.waitForAll()
            }
            await writer.finishWriting()
            guard writer.status == .completed else {
                throw MediaProcessor.ProcessingError.failed(writer.error)
            }
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }

    /// Builds an `AVMutableAudioMix` that smoothly ducks `secondaryTracks` whenever
    /// `voiceTrack` has active spoken energy.
    public static func makeAutoDuckAudioMix(
        voiceTrack: AVAssetTrack,
        secondaryTracks: [AVAssetTrack],
        duckLevel: Float = 0.28
    ) async -> AVMutableAudioMix? {
        guard !secondaryTracks.isEmpty else { return nil }
        guard let asset = voiceTrack.asset else { return nil }
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let sampleRate = 16_000.0
        let out = AVAssetReaderTrackOutput(track: voiceTrack, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { return nil }
        reader.add(out)
        guard reader.startReading() else { return nil }

        let windowSamples = Int(sampleRate * 0.12)
        var sumSq = 0.0
        var count = 0
        var activeWindows: [Bool] = []
        while let sample = out.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr) == noErr,
                  let ptr, length >= 4 else { continue }
            let floats = UnsafeRawPointer(ptr).assumingMemoryBound(to: Float.self)
            let n = length / MemoryLayout<Float>.size
            for i in 0..<n {
                let v = Double(floats[i])
                sumSq += v * v
                count += 1
                if count >= windowSamples {
                    let rms = sqrt(sumSq / Double(count))
                    activeWindows.append(rms > 0.015) // ~ -36 dBFS
                    sumSq = 0
                    count = 0
                }
            }
        }
        guard activeWindows.contains(true) else { return nil }

        let windowDuration = Double(windowSamples) / sampleRate
        let params: [AVMutableAudioMixInputParameters] = secondaryTracks.map { track in
            let p = AVMutableAudioMixInputParameters(track: track)
            var wasDucked = false
            for (idx, active) in activeWindows.enumerated() where active != wasDucked {
                let t = CMTime(seconds: Double(idx) * windowDuration, preferredTimescale: 600)
                let ramp = CMTime(seconds: 0.18, preferredTimescale: 600)
                p.setVolumeRamp(
                    fromStartVolume: wasDucked ? duckLevel : 1.0,
                    toEndVolume: active ? duckLevel : 1.0,
                    timeRange: CMTimeRange(start: t, duration: ramp)
                )
                wasDucked = active
            }
            return p
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = params
        return mix
    }

    // MARK: - DSP Internals

    private static func measureNormalizationGain(url: URL) async throws -> Float {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { return 1.0 }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(output) else { return 1.0 }
        reader.add(output)
        guard reader.startReading() else { return 1.0 }

        var activeSumSq = 0.0
        var activeCount = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr) == noErr,
                  let ptr, length >= 4 else { continue }
            let floats = UnsafeRawPointer(ptr).assumingMemoryBound(to: Float.self)
            let n = length / MemoryLayout<Float>.size
            for i in 0..<n {
                let v = Double(floats[i])
                if abs(v) > 0.008 { // Ignore dead silence when measuring speech level
                    activeSumSq += v * v
                    activeCount += 1
                }
            }
        }
        guard activeCount > 200 else { return 1.0 }
        let rms = Float(sqrt(activeSumSq / Double(activeCount)))
        guard rms > 0.0005 else { return 1.0 }
        let targetRMS: Float = 0.158 // -16 dBFS
        return min(max(targetRMS / rms, 0.5), 4.0)
    }

    private static func pumpPassthrough(from output: AVAssetReaderTrackOutput, to input: AVAssetWriterInput, label: String) async {
        let queue = DispatchQueue(label: "app.velo.\(label)")
        let pair = UncheckedSendable((output, input))
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var finished = false
            pair.value.1.requestMediaDataWhenReady(on: queue) {
                let (output, input) = pair.value
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    guard let sample = output.copyNextSampleBuffer(), input.append(sample) else {
                        finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }
                }
            }
        }
    }

    private static func pumpEnhancedAudio(
        from output: AVAssetReaderAudioMixOutput,
        to input: AVAssetWriterInput,
        voiceIsolation: Bool,
        gain: Float
    ) async throws {
        let queue = DispatchQueue(label: "app.velo.audioenh.pcm")
        let state = PCMFilterState(sampleRate: Float(AudioFormat.sampleRate))
        let box = UncheckedSendable((output, input, state))

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var finished = false
            box.value.1.requestMediaDataWhenReady(on: queue) {
                let (output, input, state) = box.value
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    guard let sample = output.copyNextSampleBuffer() else {
                        finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }
                    processSampleBufferInPlace(sample, state: state, voiceIsolation: voiceIsolation, gain: gain)
                    if !input.append(sample) {
                        finished = true
                        input.markAsFinished()
                        continuation.resume(throwing: MediaProcessor.ProcessingError.failed(nil))
                        return
                    }
                }
            }
        }
    }

    private static func processSampleBufferInPlace(
        _ sample: CMSampleBuffer,
        state: PCMFilterState,
        voiceIsolation: Bool,
        gain: Float
    ) {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return }
        var length = 0
        var ptr: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(
            block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr
        ) == noErr, let ptr, length >= 4 else { return }

        let totalFloats = length / MemoryLayout<Float>.size
        let samples = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: Float.self)
        let channels = AudioFormat.channels
        let frames = totalFloats / channels
        guard frames > 0 else { return }

        if voiceIsolation {
            // 1. Envelope noise gate + 85 Hz 1-pole high-pass per channel to strip AC hum & rumble.
            let hpAlpha: Float = 0.9889 // ~85 Hz @ 48 kHz
            var sumSq: Float = 0
            vDSP_svesq(samples, 1, &sumSq, vDSP_Length(totalFloats))
            let bufferRMS = sqrt(sumSq / Float(totalFloats))
            let gateTarget: Float = bufferRMS < 0.0055 ? 0.18 : 1.0

            for f in 0..<frames {
                state.gateGain += (gateTarget - state.gateGain) * 0.002
                let idxL = f * channels
                let inL = samples[idxL]
                let hpL = hpAlpha * (state.prevY[0] + inL - state.prevX[0])
                state.prevX[0] = inL
                state.prevY[0] = hpL
                samples[idxL] = softLimit(hpL * state.gateGain * gain)

                if channels > 1 {
                    let idxR = idxL + 1
                    let inR = samples[idxR]
                    let hpR = hpAlpha * (state.prevY[1] + inR - state.prevX[1])
                    state.prevX[1] = inR
                    state.prevY[1] = hpR
                    samples[idxR] = softLimit(hpR * state.gateGain * gain)
                }
            }
        } else if abs(gain - 1.0) > 0.01 {
            var g = gain
            vDSP_vsmul(samples, 1, &g, samples, 1, vDSP_Length(totalFloats))
            for i in 0..<totalFloats where abs(samples[i]) > 0.92 {
                samples[i] = softLimit(samples[i])
            }
        }
    }

    private static func softLimit(_ x: Float) -> Float {
        abs(x) <= 0.85 ? x : tanh(x)
    }

    private final class PCMFilterState {
        var prevX: [Float] = [0, 0]
        var prevY: [Float] = [0, 0]
        var gateGain: Float = 1.0

        init(sampleRate: Float) {
            _ = sampleRate
        }
    }
}
