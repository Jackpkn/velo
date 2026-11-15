import AVFoundation
import CoreMedia
import VeloCore

/// Writes ScreenCaptureKit sample buffers to a movie file in real time.
///
/// Thread-safety: every method except `pause`/`resume`/`timelineSnapshot` must be
/// called on `queue` (the same serial queue ScreenCaptureKit delivers samples on).
/// System audio and microphone go to separate tracks; `MediaProcessor` mixes them
/// down into one track once recording ends, which keeps the realtime path cheap.
final class CaptureWriter {
    enum AudioSource: CaseIterable {
        case system
        case microphone
    }

    struct Configuration {
        var outputURL: URL
        var width: Int
        var height: Int
        var frameRate: Int
        var codec: VideoCodec
        var audioSources: Set<AudioSource>
    }

    enum WriterError: LocalizedError {
        case cannotAddInput
        case noFramesCaptured
        case writerFailed(Error?)

        var errorDescription: String? {
            switch self {
            case .cannotAddInput: "The video writer could not be configured."
            case .noFramesCaptured: "No video frames were captured. Check Screen Recording permission."
            case .writerFailed(let error): error?.localizedDescription ?? "The video writer failed."
            }
        }
    }

    let queue: DispatchQueue
    let configuration: Configuration

    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private var audioInputs: [AudioSource: AVAssetWriterInput] = [:]

    // Mutated only on `queue`.
    private var timeline = RecordingTimeline()
    private var lastPTS: [ObjectIdentifier: CMTime] = [:]
    private var lastVideoSample: CMSampleBuffer?
    private var isFinishing = false

    init(configuration: Configuration, queue: DispatchQueue) throws {
        self.configuration = configuration
        self.queue = queue

        writer = try AVAssetWriter(outputURL: configuration.outputURL, fileType: .mov)
        writer.shouldOptimizeForNetworkUse = false

        let bitRate = VideoEncodingProfile.averageBitRate(
            width: configuration.width,
            height: configuration.height,
            frameRate: configuration.frameRate,
            codec: configuration.codec
        )
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitRate,
            AVVideoExpectedSourceFrameRateKey: configuration.frameRate,
            AVVideoMaxKeyFrameIntervalDurationKey: 2,
            AVVideoAllowFrameReorderingKey: false,
        ]
        if configuration.codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: configuration.codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: configuration.width,
            AVVideoHeightKey: configuration.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: compression,
        ])
        videoInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(videoInput) else { throw WriterError.cannotAddInput }
        writer.add(videoInput)

        for source in AudioSource.allCases where configuration.audioSources.contains(source) {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.audioSettings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw WriterError.cannotAddInput }
            writer.add(input)
            audioInputs[source] = input
        }

        guard writer.startWriting() else { throw WriterError.writerFailed(writer.error) }
    }

    static let audioSettings: [String: Any] = {
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 160_000,
            AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
        ]
    }()

    // MARK: - Sample intake (on `queue`)

    func appendVideo(_ sample: CMSampleBuffer) {
        guard !isFinishing, writer.status == .writing else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)

        if !timeline.hasStarted {
            timeline.start(at: pts)
            writer.startSession(atSourceTime: .zero)
        }
        if append(sample, to: videoInput, hostPTS: pts) {
            lastVideoSample = sample
        }
    }

    func appendAudio(_ sample: CMSampleBuffer, from source: AudioSource) {
        guard !isFinishing, writer.status == .writing, timeline.hasStarted,
              let input = audioInputs[source] else { return }
        append(sample, to: input, hostPTS: CMSampleBufferGetPresentationTimeStamp(sample))
    }

    @discardableResult
    private func append(_ sample: CMSampleBuffer, to input: AVAssetWriterInput, hostPTS: CMTime) -> Bool {
        guard let outputPTS = timeline.outputTime(for: hostPTS) else { return false }

        // AVAssetWriter rejects non-increasing timestamps per track.
        let key = ObjectIdentifier(input)
        if let last = lastPTS[key], outputPTS <= last { return false }
        guard input.isReadyForMoreMediaData,
              let retimed = sample.retimed(by: outputPTS - hostPTS)
        else { return false }

        if input.append(retimed) {
            lastPTS[key] = outputPTS
            return true
        }
        return false
    }

    // MARK: - Control (any thread)

    func pause() {
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        queue.async { self.timeline.pause(at: now) }
    }

    func resume() {
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        queue.async { self.timeline.resume(at: now) }
    }

    func timelineSnapshot() -> RecordingTimeline {
        queue.sync { timeline }
    }

    // MARK: - Completion

    /// Finalizes the file. Returns the timeline used, so callers can map
    /// interaction timestamps onto the same clock.
    func finish() async throws -> RecordingTimeline {
        let (timeline, hasVideo): (RecordingTimeline, Bool) = queue.sync {
            isFinishing = true
            // Make sure the movie lasts until the moment the user hit stop, even if
            // the screen was static and ScreenCaptureKit sent no new frames.
            let now = CMClockGetTime(CMClockGetHostTimeClock())
            if let lastVideoSample, let end = self.timeline.outputTime(for: now) ?? lastPTS[ObjectIdentifier(videoInput)] {
                let lastPTSValue = lastPTS[ObjectIdentifier(videoInput)] ?? .zero
                if end > lastPTSValue, videoInput.isReadyForMoreMediaData,
                   let tail = lastVideoSample.retimed(to: end) {
                    videoInput.append(tail)
                }
            }
            return (self.timeline, lastPTS[ObjectIdentifier(videoInput)] != nil)
        }

        guard hasVideo else {
            writer.cancelWriting()
            throw WriterError.noFramesCaptured
        }

        videoInput.markAsFinished()
        audioInputs.values.forEach { $0.markAsFinished() }
        await writer.finishWriting()

        guard writer.status == .completed else { throw WriterError.writerFailed(writer.error) }
        return timeline
    }

    func cancel() {
        queue.sync { isFinishing = true }
        writer.cancelWriting()
        try? FileManager.default.removeItem(at: configuration.outputURL)
    }
}

private extension CMSampleBuffer {
    /// Copy of the buffer with every timing entry shifted by `offset`.
    func retimed(by offset: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(self, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        guard count > 0 else { return nil }

        var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(self, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count)
        for index in timing.indices {
            timing[index].presentationTimeStamp = timing[index].presentationTimeStamp + offset
            if timing[index].decodeTimeStamp.isValid {
                timing[index].decodeTimeStamp = timing[index].decodeTimeStamp + offset
            }
        }

        var copy: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: self,
            sampleTimingEntryCount: count,
            sampleTimingArray: &timing,
            sampleBufferOut: &copy
        )
        return copy
    }

    /// Copy of a single-frame buffer presented at exactly `time`.
    func retimed(to time: CMTime) -> CMSampleBuffer? {
        retimed(by: time - CMSampleBufferGetPresentationTimeStamp(self))
    }
}
