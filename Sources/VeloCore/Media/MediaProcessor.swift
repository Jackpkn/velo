import AVFoundation

/// Offline media jobs that run after capture: finalizing raw captures and trimming.
///
/// Both go through a single AVAssetReader → AVAssetWriter pipeline:
///  * all audio tracks are mixed into one stereo AAC track (system audio + mic),
///    so the file sounds right in every player, not just QuickTime;
///  * video is passed through untouched when finalizing (fast, lossless) and
///    re-encoded with hardware when trimming (frame-accurate cuts).
public enum MediaProcessor {
    public enum ProcessingError: LocalizedError {
        case noMedia
        case cannotAdd
        case failed(Error?)

        public var errorDescription: String? {
            switch self {
            case .noMedia: "The recording has no video or audio."
            case .cannotAdd: "The export could not be configured."
            case .failed(let error): error?.localizedDescription ?? "Processing failed."
            }
        }
    }

    /// Converts a raw capture (.mov with separate audio tracks) into the final shareable
    /// .mp4 (or .m4a when `output` has that extension, for audio-only recordings).
    public static func finalize(capture: URL, to output: URL) async throws {
        try await process(input: capture, output: output, timeRange: nil, reencodeVideo: false)
    }

    /// Writes a frame-accurate copy of `input` covering `start...end` seconds.
    public static func trim(_ input: URL, to output: URL, start: Double, end: Double) async throws {
        let range = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            end: CMTime(seconds: end, preferredTimescale: 600)
        )
        try await process(input: input, output: output, timeRange: range, reencodeVideo: true)
    }

    // MARK: - Pipeline

    private static func process(input: URL, output: URL, timeRange: CMTimeRange?, reencodeVideo: Bool) async throws {
        let asset = AVURLAsset(url: input)
        let videoTrack = try await asset.loadTracks(withMediaType: .video).first
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard videoTrack != nil || !audioTracks.isEmpty else { throw ProcessingError.noMedia }

        try? FileManager.default.removeItem(at: output)

        let reader = try AVAssetReader(asset: asset)
        if let timeRange { reader.timeRange = timeRange }
        // Audio-only recordings become .m4a; everything else .mp4.
        let fileType: AVFileType = output.pathExtension.lowercased() == "m4a" ? .m4a : .mp4
        let writer = try AVAssetWriter(outputURL: output, fileType: fileType)
        writer.shouldOptimizeForNetworkUse = true

        var pairs: [(AVAssetReaderOutput, AVAssetWriterInput, String)] = []

        // Video
        if let videoTrack {
            let (videoOutput, videoInput) = try await videoPipeline(for: videoTrack, reencode: reencodeVideo)
            guard reader.canAdd(videoOutput), writer.canAdd(videoInput) else { throw ProcessingError.cannotAdd }
            reader.add(videoOutput)
            writer.add(videoInput)
            pairs.append((videoOutput, videoInput, "video"))
        }

        // Audio: mix every track down to one.
        if !audioTracks.isEmpty {
            let mixOutput = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: AudioFormat.pcmSettings)
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: AudioFormat.aacSettings)
            guard reader.canAdd(mixOutput), writer.canAdd(audioInput) else { throw ProcessingError.cannotAdd }
            reader.add(mixOutput)
            writer.add(audioInput)
            pairs.append((mixOutput, audioInput, "audio"))
        }

        guard reader.startReading() else { throw ProcessingError.failed(reader.error) }
        guard writer.startWriting() else { throw ProcessingError.failed(writer.error) }
        writer.startSession(atSourceTime: timeRange?.start ?? .zero)

        await withTaskGroup(of: Void.self) { group in
            for (output, input, label) in pairs {
                let pair = UncheckedSendable((output, input))
                group.addTask { await pump(from: pair.value.0, to: pair.value.1, label: label) }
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

    /// Passthrough (lossless, fast) or hardware re-encode (frame-accurate trims).
    private static func videoPipeline(
        for track: AVAssetTrack, reencode: Bool
    ) async throws -> (AVAssetReaderTrackOutput, AVAssetWriterInput) {
        let formatHint = try await track.load(.formatDescriptions).first
        let transform = try await track.load(.preferredTransform)
        let output: AVAssetReaderTrackOutput
        let input: AVAssetWriterInput

        if reencode {
            let naturalSize = try await track.load(.naturalSize)
            let frameRate = try await track.load(.nominalFrameRate)
            let codecType = formatHint.map { CMFormatDescriptionGetMediaSubType($0) }
            output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            ])
            let codec: VideoCodec = codecType == kCMVideoCodecType_HEVC ? .hevc : .h264
            let width = VideoEncodingProfile.evenPixels(Double(naturalSize.width))
            let height = VideoEncodingProfile.evenPixels(Double(naturalSize.height))
            input = AVAssetWriterInput(mediaType: .video, outputSettings: [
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
            output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: formatHint)
        }
        output.alwaysCopiesSampleData = false
        input.transform = transform
        return (output, input)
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
