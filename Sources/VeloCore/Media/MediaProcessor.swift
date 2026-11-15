import AVFoundation
import CoreImage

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
        case needMultipleClips
        case cannotAdd
        case failed(Error?)

        public var errorDescription: String? {
            switch self {
            case .noMedia: "The recording has no video or audio."
            case .needMultipleClips: "Select at least two recordings to combine."
            case .cannotAdd: "The export could not be configured."
            case .failed(let error): error?.localizedDescription ?? "Processing failed."
            }
        }
    }

    /// Combines multiple clips sequentially into one `.mp4` (or `.m4a` if audio-only),
    /// returning each input's inserted duration so sidecars can be re-timed to match.
    @discardableResult
    public static func stitch(_ inputs: [URL], to output: URL) async throws -> [Double] {
        guard inputs.count >= 2 else { throw ProcessingError.needMultipleClips }
        try? FileManager.default.removeItem(at: output)

        struct Clip {
            var asset: AVURLAsset
            var duration: CMTime
            var videoTrack: AVAssetTrack?
            var audioTracks: [AVAssetTrack]
            var orientedSize: CGSize
            var preferredTransform: CGAffineTransform
        }

        var clips: [Clip] = []
        for url in inputs {
            let asset = AVURLAsset(url: url)
            let assetDuration = try await asset.load(.duration)
            guard assetDuration.isNumeric, assetDuration > .zero else { continue }
            let vTrack = try await asset.loadTracks(withMediaType: .video).first
            let aTracks = try await asset.loadTracks(withMediaType: .audio)
            guard vTrack != nil || !aTracks.isEmpty else { continue }

            var orientedSize = CGSize(width: 1280, height: 720)
            var transform = CGAffineTransform.identity
            if let vTrack {
                let rawSize = try await vTrack.load(.naturalSize)
                transform = try await vTrack.load(.preferredTransform)
                let transformed = CGRect(origin: .zero, size: rawSize).applying(transform)
                orientedSize = CGSize(width: abs(transformed.width), height: abs(transformed.height))
            }
            clips.append(Clip(
                asset: asset,
                duration: CMTimeConvertScale(assetDuration, timescale: 600, method: .default),
                videoTrack: vTrack,
                audioTracks: aTracks,
                orientedSize: orientedSize,
                preferredTransform: transform
            ))
        }

        guard clips.count >= 2 else { throw ProcessingError.needMultipleClips }
        let wantsAudioOnly = output.pathExtension.lowercased() == "m4a" || !clips.contains { $0.videoTrack != nil }
        let hasAnyAudio = clips.contains { !$0.audioTracks.isEmpty }

        let firstVideoSize = clips.first(where: { $0.videoTrack != nil })?.orientedSize ?? CGSize(width: 1280, height: 720)
        let renderWidth = VideoEncodingProfile.evenPixels(Double(firstVideoSize.width))
        let renderHeight = VideoEncodingProfile.evenPixels(Double(firstVideoSize.height))
        let renderSize = CGSize(width: renderWidth, height: renderHeight)

        let fileType: AVFileType = wantsAudioOnly ? .m4a : .mp4
        let writer = try AVAssetWriter(outputURL: output, fileType: fileType)
        writer.shouldOptimizeForNetworkUse = true

        var videoInput: AVAssetWriterInput?
        var pixelAdaptor: AVAssetWriterInputPixelBufferAdaptor?
        if !wantsAudioOnly {
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: renderWidth,
                AVVideoHeightKey: renderHeight,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: VideoEncodingProfile.averageBitRate(
                        width: renderWidth, height: renderHeight, frameRate: 30, codec: .h264
                    ),
                ],
            ])
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: renderWidth,
                    kCVPixelBufferHeightKey as String: renderHeight,
                ]
            )
            guard writer.canAdd(input) else { throw ProcessingError.cannotAdd }
            writer.add(input)
            videoInput = input
            pixelAdaptor = adaptor
        }

        var audioInput: AVAssetWriterInput?
        if hasAnyAudio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: AudioFormat.aacSettings)
            guard writer.canAdd(input) else { throw ProcessingError.cannotAdd }
            writer.add(input)
            audioInput = input
        }

        guard writer.startWriting() else { throw ProcessingError.failed(writer.error) }
        writer.startSession(atSourceTime: .zero)

        // Precompute non-overlapping timeline offsets for each clip so video and
        // audio pumps can advance independently across clip boundaries without stalling.
        var clipOffsets: [CMTime] = []
        var totalDuration = CMTime.zero
        for clip in clips {
            clipOffsets.append(totalDuration)
            totalDuration = CMTimeAdd(totalDuration, clip.duration)
        }
        let insertedDurations = clips.map { $0.duration.seconds }

        let sendableClips = clips.map {
            StitchClip(
                url: $0.asset.url,
                offset: .zero,
                duration: $0.duration,
                hasVideo: $0.videoTrack != nil,
                hasAudio: !$0.audioTracks.isEmpty,
                preferredTransform: $0.preferredTransform
            )
        }
        let indexedClips = zip(sendableClips, clipOffsets).map { clip, offset -> StitchClip in
            var copy = clip
            copy.offset = offset
            return copy
        }

        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                if let videoInput, let pixelAdaptor {
                    let vBox = UncheckedSendable((videoInput, pixelAdaptor))
                    group.addTask {
                        try await Self.pumpVideoSequence(
                            clips: indexedClips,
                            renderSize: renderSize,
                            input: vBox.value.0,
                            adaptor: vBox.value.1
                        )
                    }
                }
                if let audioInput {
                    let aBox = UncheckedSendable(audioInput)
                    group.addTask {
                        try await Self.pumpAudioSequence(
                            clips: indexedClips,
                            input: aBox.value
                        )
                    }
                }
                try await group.waitForAll()
            }

            writer.endSession(atSourceTime: totalDuration)
            await writer.finishWriting()
            guard writer.status == .completed else { throw ProcessingError.failed(writer.error) }
            return insertedDurations
        } catch {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }

    private struct StitchClip: Sendable {
        var url: URL
        var offset: CMTime
        var duration: CMTime
        var hasVideo: Bool
        var hasAudio: Bool
        var preferredTransform: CGAffineTransform
    }

    private static func pumpVideoSequence(
        clips: [StitchClip],
        renderSize: CGSize,
        input: AVAssetWriterInput,
        adaptor: AVAssetWriterInputPixelBufferAdaptor
    ) async throws {
        // Prepare one AVAssetReader per video clip up front on an async context, then
        // consume them sequentially on a dedicated serial queue.
        var stages: [(offset: CMTime, duration: CMTime, transform: CGAffineTransform, reader: AVAssetReader?, output: AVAssetReaderTrackOutput?)] = []
        for clip in clips {
            if clip.hasVideo {
                let asset = AVURLAsset(url: clip.url)
                if let track = try await asset.loadTracks(withMediaType: .video).first {
                    let reader = try AVAssetReader(asset: asset)
                    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    ])
                    output.alwaysCopiesSampleData = false
                    guard reader.canAdd(output) else { throw ProcessingError.cannotAdd }
                    reader.add(output)
                    guard reader.startReading() else { throw ProcessingError.failed(reader.error) }
                    stages.append((clip.offset, clip.duration, clip.preferredTransform, reader, output))
                    continue
                }
            }
            stages.append((clip.offset, clip.duration, .identity, nil, nil))
        }

        let queue = DispatchQueue(label: "app.velo.stitch.video")
        let ciContext = CIContext()
        let box = UncheckedSendable((input, adaptor, stages, ciContext))

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var index = 0
            var emittedFallback = false
            var lastPTS = CMTime.invalid
            var finished = false

            box.value.0.requestMediaDataWhenReady(on: queue) {
                let (input, adaptor, stages, ciContext) = box.value
                guard !finished else { return }

                while input.isReadyForMoreMediaData {
                    guard index < stages.count else {
                        finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }

                    let stage = stages[index]
                    if let output = stage.output, let reader = stage.reader {
                        if let sample = output.copyNextSampleBuffer() {
                            guard let src = CMSampleBufferGetImageBuffer(sample) else { continue }
                            let rawPTS = CMSampleBufferGetPresentationTimeStamp(sample)
                            guard rawPTS < stage.duration else { continue }
                            let pts = CMTimeAdd(rawPTS, stage.offset)
                            if !lastPTS.isValid || pts > lastPTS,
                               let out = renderClipFrame(src, preferredTransform: stage.transform,
                                                         into: renderSize, pool: adaptor.pixelBufferPool, context: ciContext) {
                                adaptor.append(out, withPresentationTime: pts)
                                lastPTS = pts
                            }
                        } else if reader.status == .failed {
                            finished = true
                            input.markAsFinished()
                            continuation.resume(throwing: ProcessingError.failed(reader.error))
                            return
                        } else {
                            index += 1
                            emittedFallback = false
                        }
                    } else {
                        if !emittedFallback, let pool = adaptor.pixelBufferPool {
                            var black: CVPixelBuffer?
                            if CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &black) == kCVReturnSuccess,
                               let black {
                                ciContext.render(CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: renderSize)), to: black)
                                let pts = (!lastPTS.isValid || stage.offset > lastPTS)
                                    ? stage.offset
                                    : CMTimeAdd(lastPTS, CMTime(value: 1, timescale: 600))
                                adaptor.append(black, withPresentationTime: pts)
                                lastPTS = pts
                            }
                            emittedFallback = true
                        }
                        index += 1
                        emittedFallback = false
                    }
                }
            }
        }
    }

    private static func pumpAudioSequence(
        clips: [StitchClip],
        input: AVAssetWriterInput
    ) async throws {
        var stages: [(offset: CMTime, duration: CMTime, reader: AVAssetReader?, output: AVAssetReaderAudioMixOutput?)] = []
        for clip in clips {
            if clip.hasAudio {
                let asset = AVURLAsset(url: clip.url)
                let tracks = try await asset.loadTracks(withMediaType: .audio)
                if !tracks.isEmpty {
                    let reader = try AVAssetReader(asset: asset)
                    let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: AudioFormat.pcmSettings)
                    output.alwaysCopiesSampleData = false
                    guard reader.canAdd(output) else { throw ProcessingError.cannotAdd }
                    reader.add(output)
                    guard reader.startReading() else { throw ProcessingError.failed(reader.error) }
                    stages.append((clip.offset, clip.duration, reader, output))
                    continue
                }
            }
            stages.append((clip.offset, clip.duration, nil, nil))
        }

        let queue = DispatchQueue(label: "app.velo.stitch.audio")
        let box = UncheckedSendable((input, stages))

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var index = 0
            var lastEndPTS = CMTime.invalid
            var finished = false

            box.value.0.requestMediaDataWhenReady(on: queue) {
                let (input, stages) = box.value
                guard !finished else { return }

                while input.isReadyForMoreMediaData {
                    guard index < stages.count else {
                        finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }

                    let stage = stages[index]
                    if let output = stage.output, let reader = stage.reader {
                        if let sample = output.copyNextSampleBuffer() {
                            let rawPTS = CMSampleBufferGetPresentationTimeStamp(sample)
                            guard rawPTS < stage.duration else { continue }
                            let shiftedPTS = CMTimeAdd(rawPTS, stage.offset)
                            guard !lastEndPTS.isValid || shiftedPTS >= lastEndPTS else { continue }
                            do {
                                let shifted = try offsetAudioSample(sample, by: stage.offset)
                                input.append(shifted)
                                let dur = CMSampleBufferGetDuration(sample)
                                let effectiveDur = dur.isValid ? dur : CMTime(value: 1024, timescale: 48_000)
                                lastEndPTS = CMTimeAdd(shiftedPTS, effectiveDur)
                            } catch {
                                finished = true
                                input.markAsFinished()
                                continuation.resume(throwing: error)
                                return
                            }
                        } else if reader.status == .failed {
                            finished = true
                            input.markAsFinished()
                            continuation.resume(throwing: ProcessingError.failed(reader.error))
                            return
                        } else {
                            index += 1
                        }
                    } else {
                        index += 1
                    }
                }
            }
        }
    }

    private static func renderClipFrame(
        _ buffer: CVPixelBuffer,
        preferredTransform: CGAffineTransform,
        into renderSize: CGSize,
        pool: CVPixelBufferPool?,
        context: CIContext
    ) -> CVPixelBuffer? {
        let srcW = CVPixelBufferGetWidth(buffer)
        let srcH = CVPixelBufferGetHeight(buffer)
        if preferredTransform == .identity,
           srcW == Int(renderSize.width),
           srcH == Int(renderSize.height) {
            return buffer
        }
        guard let pool else { return nil }
        var outBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outBuffer) == kCVReturnSuccess,
              let outBuffer else { return nil }

        var image = CIImage(cvPixelBuffer: buffer)
        if preferredTransform != .identity {
            let transform = aspectFitTransform(
                from: CGSize(width: srcW, height: srcH),
                preferredTransform: preferredTransform,
                into: renderSize
            )
            image = image.transformed(by: transform, highQualityDownsample: true)
        } else {
            let scale = min(renderSize.width / CGFloat(srcW), renderSize.height / CGFloat(srcH))
            let dx = (renderSize.width - CGFloat(srcW) * scale) / 2
            let dy = (renderSize.height - CGFloat(srcH) * scale) / 2
            image = image
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
                .transformed(by: CGAffineTransform(translationX: dx, y: dy))
        }
        let canvas = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: renderSize))
        context.render(image.composited(over: canvas).cropped(to: CGRect(origin: .zero, size: renderSize)), to: outBuffer)
        return outBuffer
    }

    private static func offsetAudioSample(_ sample: CMSampleBuffer, by offset: CMTime) throws -> CMSampleBuffer {
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        var infos = Array(repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: count, arrayToFill: &infos, entriesNeededOut: &count)
        for i in 0..<infos.count {
            infos[i].decodeTimeStamp = .invalid
            if infos[i].presentationTimeStamp.isValid {
                infos[i].presentationTimeStamp = CMTimeAdd(infos[i].presentationTimeStamp, offset)
            }
        }
        var copy: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sample,
            sampleTimingEntryCount: count,
            sampleTimingArray: &infos,
            sampleBufferOut: &copy
        )
        guard status == noErr, let copy else { throw ProcessingError.failed(nil) }
        return copy
    }

    /// Concatenates `.velo.json` interaction logs and `.transcript.json` transcripts across stitched clips.
    public static func stitchSidecars(for inputs: [URL], durations: [Double], to output: URL) {
        var offset = 0.0
        var combinedEvents: [InteractionEvent] = []
        var combinedCursor: [CursorSample] = []
        var combinedContexts: [ContextSample] = []
        var firstCaptureSize: CGSize = .zero
        var anyHidden = false

        var combinedWords: [TranscriptWord] = []
        var transcriptLocale: String?

        for (index, input) in inputs.enumerated() {
            let duration = durations.indices.contains(index) ? durations[index] : 0
            if let log = try? InteractionLog.read(from: RecordingLibrary.sidecarURL(for: input)) {
                if firstCaptureSize == .zero {
                    firstCaptureSize = CGSize(width: log.captureWidth, height: log.captureHeight)
                }
                anyHidden = anyHidden || log.systemCursorHidden
                combinedEvents += log.events.map { var e = $0; e.time += offset; return e }
                combinedCursor += log.cursor.map { var s = $0; s.time += offset; return s }
                combinedContexts += log.contextTimeline.map { var c = $0; c.time += offset; return c }
            }
            if let transcript = try? Transcript.read(from: Transcript.sidecarURL(for: input)) {
                if transcriptLocale == nil { transcriptLocale = transcript.locale }
                combinedWords += transcript.words.map {
                    TranscriptWord(text: $0.text, start: $0.start + offset, end: $0.end + offset)
                }
            }
            offset += duration
        }

        if firstCaptureSize != .zero || !combinedEvents.isEmpty || !combinedContexts.isEmpty {
            let log = InteractionLog(
                captureSize: firstCaptureSize,
                duration: offset,
                events: combinedEvents,
                cursor: combinedCursor,
                systemCursorHidden: anyHidden,
                contextTimeline: combinedContexts
            )
            try? log.write(to: RecordingLibrary.sidecarURL(for: output))
        }
        if let locale = transcriptLocale, !combinedWords.isEmpty {
            let transcript = Transcript(locale: locale, duration: offset, words: combinedWords)
            try? transcript.write(to: Transcript.sidecarURL(for: output))
        }
    }

    private static func aspectFitTransform(
        from naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        into targetSize: CGSize
    ) -> CGAffineTransform {
        let rect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        // Normalize preferredTransform so its top-left rests at (0, 0).
        let base = preferredTransform.concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        let w = max(1, abs(rect.width)), h = max(1, abs(rect.height))
        let scale = min(targetSize.width / w, targetSize.height / h)
        let dx = (targetSize.width - w * scale) / 2
        let dy = (targetSize.height - h * scale) / 2
        return base
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: dx, y: dy))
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
