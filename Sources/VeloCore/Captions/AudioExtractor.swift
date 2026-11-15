import AVFoundation

/// Decodes the audio of a media file into a temporary 16 kHz mono PCM file.
///
/// Both speech engines read plain audio files, not movie containers, and
/// recordings may carry several audio tracks (raw captures keep system audio
/// and mic separate). Mixing everything down to one mono 16 kHz track gives the
/// recognizers exactly what their models consume and keeps the temp file small
/// (~2 MB per minute). Decoding is done by AVAssetReader; no encoder is needed.
enum AudioExtractor {
    static let sampleRate = 16_000.0

    /// Returns the duration of the source in seconds.
    static func extract(
        from source: URL,
        to destination: URL,
        progress: (Double) -> Void
    ) async throws -> Double {
        let asset = AVURLAsset(url: source)
        let audioTracks: [AVAssetTrack]
        let duration: Double
        do {
            try Task.checkCancellation()
            audioTracks = try await asset.loadTracks(withMediaType: .audio)
            duration = try await asset.load(.duration).seconds
            try Task.checkCancellation()
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw TranscriptionError.unreadableMedia(error.localizedDescription)
        }
        guard !audioTracks.isEmpty else { throw TranscriptionError.noAudioTrack }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]

        let reader: AVAssetReader
        let file: AVAudioFile
        do {
            reader = try AVAssetReader(asset: asset)
            try? FileManager.default.removeItem(at: destination)
            file = try AVAudioFile(forWriting: destination, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch {
            throw TranscriptionError.unreadableMedia(error.localizedDescription)
        }

        let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw TranscriptionError.unreadableMedia(nil) }
        reader.add(output)
        guard reader.startReading() else {
            throw TranscriptionError.unreadableMedia(reader.error?.localizedDescription)
        }

        // Decoding runs far faster than realtime (seconds for a long
        // recording), so a straight loop is simpler than callback pumping.
        // We still yield and honour cancellation between buffers.
        var framesWritten: AVAudioFramePosition = 0
        var lastReported = -1.0
        while let sampleBuffer = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
            guard frames > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)
            else { continue }
            buffer.frameLength = frames
            let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList
            )
            guard status == noErr else {
                reader.cancelReading()
                throw TranscriptionError.unreadableMedia("Audio could not be decoded (\(status)).")
            }
            do {
                try file.write(from: buffer)
            } catch {
                reader.cancelReading()
                throw TranscriptionError.unreadableMedia(error.localizedDescription)
            }
            framesWritten += AVAudioFramePosition(frames)

            if duration > 0 {
                let fraction = min(1, Double(framesWritten) / sampleRate / duration)
                if fraction - lastReported >= 0.01 {
                    lastReported = fraction
                    progress(fraction)
                }
            }
            await Task.yield()
        }

        guard reader.status == .completed else {
            throw TranscriptionError.unreadableMedia(reader.error?.localizedDescription)
        }
        // Flush the header now so the engines see the complete file.
        file.close()
        progress(1)
        return duration.isFinite && duration > 0 ? duration : Double(framesWritten) / sampleRate
    }
}
