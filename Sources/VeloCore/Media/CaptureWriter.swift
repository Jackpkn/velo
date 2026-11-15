import AVFoundation
import CoreMedia

/// Writes capture sample buffers to a movie file in real time.
///
/// Thread-safety: `appendVideo`/`appendAudio` must be called on `queue` (the same
/// serial queue ScreenCaptureKit delivers samples on). The control methods
/// (`pause`, `resume`, `timelineSnapshot`, `finish`, `cancel`) are safe from any thread.
///
/// System audio and microphone go to separate tracks; `MediaProcessor` mixes them
/// down into one track after recording, which keeps the realtime path cheap.
public final class CaptureWriter: @unchecked Sendable {
    public enum AudioSource: CaseIterable, Sendable {
        case system
        case microphone
    }

    public struct Configuration {
        public var outputURL: URL
        public var width: Int
        public var height: Int
        public var frameRate: Int
        public var codec: VideoCodec
        public var audioSources: Set<AudioSource>
        /// False for audio-only recordings: no video track, the clock starts at the first audio sample.
        public var includesVideo: Bool

        public init(
            outputURL: URL, width: Int, height: Int, frameRate: Int, codec: VideoCodec,
            audioSources: Set<AudioSource>, includesVideo: Bool = true
        ) {
            self.outputURL = outputURL
            self.width = width
            self.height = height
            self.frameRate = frameRate
            self.codec = codec
            self.audioSources = audioSources
            self.includesVideo = includesVideo
        }

        public static func audioOnly(outputURL: URL, audioSources: Set<AudioSource>) -> Configuration {
            Configuration(outputURL: outputURL, width: 0, height: 0, frameRate: 0, codec: .h264,
                          audioSources: audioSources, includesVideo: false)
        }
    }

    public enum WriterError: LocalizedError {
        case cannotAddInput
        case noFramesCaptured
        case noAudioSources
        case writerFailed(Error?)

        public var errorDescription: String? {
            switch self {
            case .cannotAddInput: "The video writer could not be configured."
            case .noFramesCaptured: "Nothing was captured. Check Screen Recording, Camera and Microphone permissions."
            case .noAudioSources: "Turn on the microphone or system audio to record audio."
            case .writerFailed(let error): error?.localizedDescription ?? "The video writer failed."
            }
        }
    }

    public let queue: DispatchQueue
    public let configuration: Configuration

    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput?
    private var audioInputs: [AudioSource: AVAssetWriterInput] = [:]

    // Mutated only on `queue`.
    private var timeline = RecordingTimeline()
    private var lastPTS: [ObjectIdentifier: CMTime] = [:]
    private var lastVideoSample: CMSampleBuffer?
    private var isFinishing = false

    public init(configuration: Configuration, queue: DispatchQueue) throws {
        self.configuration = configuration
        self.queue = queue

        writer = try AVAssetWriter(outputURL: configuration.outputURL, fileType: .mov)
        writer.shouldOptimizeForNetworkUse = false

        if configuration.includesVideo {
            let input = Self.makeVideoInput(for: configuration)
            guard writer.canAdd(input) else { throw WriterError.cannotAddInput }
            writer.add(input)
            videoInput = input
        } else {
            guard !configuration.audioSources.isEmpty else { throw WriterError.noAudioSources }
            videoInput = nil
        }

        for source in AudioSource.allCases where configuration.audioSources.contains(source) {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: AudioFormat.aacSettings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw WriterError.cannotAddInput }
            writer.add(input)
            audioInputs[source] = input
        }

        guard writer.startWriting() else { throw WriterError.writerFailed(writer.error) }
    }

    private static func makeVideoInput(for configuration: Configuration) -> AVAssetWriterInput {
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
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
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
        input.expectsMediaDataInRealTime = true
        return input
    }

    // MARK: - Sample intake (on `queue`)

    public func appendVideo(_ sample: CMSampleBuffer) {
        guard !isFinishing, writer.status == .writing, let videoInput else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)

        if !timeline.hasStarted {
            timeline.start(at: pts)
            writer.startSession(atSourceTime: .zero)
        }
        if append(sample, to: videoInput, hostPTS: pts) {
            lastVideoSample = sample
        }
    }

    public func appendAudio(_ sample: CMSampleBuffer, from source: AudioSource) {
        guard !isFinishing, writer.status == .writing, let input = audioInputs[source] else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        // With video, the first frame starts the clock (so audio never precedes picture);
        // audio-only recordings start at the first audio sample instead.
        if !timeline.hasStarted {
            guard videoInput == nil else { return }
            timeline.start(at: pts)
            writer.startSession(atSourceTime: .zero)
        }
        append(sample, to: input, hostPTS: pts)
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

    public static var hostTime: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    public func pause(at time: CMTime = CaptureWriter.hostTime) {
        queue.async { self.timeline.pause(at: time) }
    }

    public func resume(at time: CMTime = CaptureWriter.hostTime) {
        queue.async { self.timeline.resume(at: time) }
    }

    public func timelineSnapshot() -> RecordingTimeline {
        queue.sync { timeline }
    }

    // MARK: - Completion

    /// Finalizes the file and returns the timeline used, so callers can map
    /// interaction timestamps onto the same clock.
    ///
    /// - Parameter stopTime: Host time the user pressed stop. ScreenCaptureKit only
    ///   delivers frames when the screen changes, so the last frame is repeated at
    ///   this time to make the video last as long as the recording did.
    public func finish(at stopTime: CMTime = CaptureWriter.hostTime) async throws -> RecordingTimeline {
        let (timeline, hasMedia): (RecordingTimeline, Bool) = queue.sync {
            isFinishing = true
            guard let videoInput else {
                return (self.timeline, !lastPTS.isEmpty)
            }
            let videoKey = ObjectIdentifier(videoInput)
            if let lastVideoSample, let lastWritten = lastPTS[videoKey] {
                let end = self.timeline.elapsed(at: stopTime)
                if end > lastWritten, videoInput.isReadyForMoreMediaData,
                   let tail = lastVideoSample.retimed(to: end), videoInput.append(tail) {
                    lastPTS[videoKey] = end
                }
            }
            return (self.timeline, lastPTS[videoKey] != nil)
        }

        guard hasMedia else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: configuration.outputURL)
            throw WriterError.noFramesCaptured
        }

        videoInput?.markAsFinished()
        audioInputs.values.forEach { $0.markAsFinished() }
        await writer.finishWriting()

        guard writer.status == .completed else { throw WriterError.writerFailed(writer.error) }
        return timeline
    }

    public func cancel() {
        queue.sync { isFinishing = true }
        writer.cancelWriting()
        try? FileManager.default.removeItem(at: configuration.outputURL)
    }
}

/// Shared audio encoding format for capture and export.
public enum AudioFormat {
    public static let sampleRate = 48_000
    public static let channels = 2

    public static let aacSettings: [String: Any] = {
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: 160_000,
            AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
        ]
    }()

    /// Interleaved 16-bit PCM, used when mixing tracks.
    public static let pcmSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: channels,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
    ]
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
