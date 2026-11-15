import CoreMedia

/// Maps capture-clock timestamps onto the output file's timeline.
///
/// ScreenCaptureKit stamps every sample with host-clock time. The output file,
/// however, must start at zero and must not contain the spans where the user
/// paused. `RecordingTimeline` owns that mapping so the writer, the on-screen
/// timer and the interaction log all agree on what "time" means.
public struct RecordingTimeline: Equatable {
    /// Host time of the first frame written to the file.
    public private(set) var origin: CMTime?
    /// Closed pause spans, in host time, in chronological order.
    public private(set) var pauses: [CMTimeRange] = []
    /// Host time at which the current (still open) pause began.
    public private(set) var pausedSince: CMTime?

    public init() {}

    public var hasStarted: Bool { origin != nil }
    public var isPaused: Bool { pausedSince != nil }

    public mutating func start(at time: CMTime) {
        guard origin == nil, time.isValid else { return }
        origin = time
    }

    public mutating func pause(at time: CMTime) {
        guard let origin, pausedSince == nil, time >= origin else { return }
        pausedSince = time
    }

    public mutating func resume(at time: CMTime) {
        guard let since = pausedSince else { return }
        pausedSince = nil
        if time > since {
            pauses.append(CMTimeRange(start: since, end: time))
        }
    }

    /// Returns the output-file time for a host timestamp, or `nil` when the
    /// sample falls before the recording started or inside a pause and must be dropped.
    public func outputTime(for time: CMTime) -> CMTime? {
        guard let origin, time.isValid, time >= origin else { return nil }
        if let since = pausedSince, time >= since { return nil }

        var removed = CMTime.zero
        for pause in pauses {
            if time >= pause.end {
                removed = removed + pause.duration
            } else if time >= pause.start {
                return nil
            }
        }
        return time - origin - removed
    }

    /// Recorded (non-paused) duration as of `time`. Used for the on-screen timer.
    public func elapsed(at time: CMTime) -> CMTime {
        guard let origin, time >= origin else { return .zero }

        var effectiveNow = time
        if let since = pausedSince, since < effectiveNow {
            effectiveNow = since
        }

        var removed = CMTime.zero
        for pause in pauses where pause.end <= effectiveNow {
            removed = removed + pause.duration
        }
        return effectiveNow - origin - removed
    }
}
