import AVFoundation
import VeloCore

/// Offline media jobs that run after capture: finalizing raw captures and trimming.
///
/// Both go through a single AVAssetReader → AVAssetWriter pipeline:
///  * all audio tracks are mixed into one stereo AAC track (system audio + mic),
///    so the file sounds right in every player, not just QuickTime;
///  * video is passed through untouched when finalizing (fast, lossless) and
///    re-encoded with hardware when trimming (frame-accurate cuts).
enum MediaProcessor {
    enum ProcessingError: LocalizedError {
        case noVideoTrack
        case cannotAdd
        case failed(Error?)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: "The recording has no video."
            case .cannotAdd: "The export could not be configured."
            case .failed(let error): error?.localizedDescription ?? "Processing failed."
            }
        }
    }

    /// Converts a raw capture (.mov with separate audio tracks) into the final shareable .mp4.
    static func finalize(capture: URL, to output: URL) async throws {
        try await process(input: capture, output: output, timeRange: nil, reencodeVideo: false)
    }

    /// Writes a frame-accurate copy of `input` covering `start...end` seconds.
    static func trim(_ input: URL, to output: URL, start: Double, end: Double) async throws {
        let range = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            end: CMTime(seconds: end, preferredTimescale: 600)
        )
        try await process(input: input, output: output, timeRange: range, reencodeVideo: true)
    }

    // MARK: - Pipeline

    private static func process(input: URL, output: URL, timeRange: CMTimeRange?, reencodeVideo: Bool) async throws {
        let asset = AVURLAsset(url: input)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw ProcessingError.noVideoTrack
        }
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let formatHint = try await videoTrack.load(.formatDescriptions).first
        let transform = try await videoTrack.load(.preferredTransform)
        let naturalSize = try await videoTrack.load(.naturalSize)
        let frameRate = try await videoTrack.load(.nominalFrameRate)
        let codecType = formatHint.map { CMFormatDescriptionGetMediaSubType($0) }

        try? FileManager.default.removeItem(at: output)

        let reader = try AVAssetReader(asset: asset)
        if let timeRange { reader.timeRange = timeRange }
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        // Video
        let videoOutput: AVAssetReaderTrackOutput
        let videoInput: AVAssetWriterInput
        if reencodeVideo {
            videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            ])
            let codec: VideoCodec = codecType == kCMVideoCodecType_HEVC ? .hevc : .h264
            let width = VideoEncodingProfile.evenPixels(Double(naturalSize.width))
            let height = VideoEncodingProfile.evenPixels(Double(naturalSize.height))
            videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: VideoEncodingProfile.averageBitRate(
                        width: width, height: height,
                        frameRate: Int(frameRate.rounded()).clamped(to: 1...120),
                        codec: codec
                    ),
                ],
            ])
        } else {
            videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
            videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: formatHint)
        }
        videoOutput.alwaysCopiesSampleData = false
        videoInput.transform = transform
        guard reader.canAdd(videoOutput), writer.canAdd(videoInput) else { throw ProcessingError.cannotAdd }
        reader.add(videoOutput)
        writer.add(videoInput)

        // Audio: mix every track down to one.
        var audioPair: (AVAssetReaderOutput, AVAssetWriterInput)?
        if !audioTracks.isEmpty {
            let mixOutput = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: CaptureWriter.audioSettings)
            guard reader.canAdd(mixOutput), writer.canAdd(audioInput) else { throw ProcessingError.cannotAdd }
            reader.add(mixOutput)
            writer.add(audioInput)
            audioPair = (mixOutput, audioInput)
        }

        guard reader.startReading() else { throw ProcessingError.failed(reader.error) }
        guard writer.startWriting() else { throw ProcessingError.failed(writer.error) }
        writer.startSession(atSourceTime: timeRange?.start ?? .zero)

        await withTaskGroup(of: Void.self) { group in
            group.addTask { await pump(from: videoOutput, to: videoInput, label: "video") }
            if let (output, input) = audioPair {
                group.addTask { await pump(from: output, to: input, label: "audio") }
            }
        }

        if reader.status == .failed {
            writer.cancelWriting()
            throw ProcessingError.failed(reader.error)
        }
        if let timeRange { writer.endSession(atSourceTime: timeRange.end) }
        await writer.finishWriting()
        guard writer.status == .completed else { throw ProcessingError.failed(writer.error) }
    }

    /// Copies samples until the reader output is exhausted.
    private static func pump(from output: AVAssetReaderOutput, to input: AVAssetWriterInput, label: String) async {
        let queue = DispatchQueue(label: "app.velo.media.\(label)")
        // Reader output and writer input are confined to `queue` from here on.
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
}

/// Wraps a value whose thread confinement is guaranteed by the caller.
struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
