import Foundation

/// The selected in/out points of a clip, always kept valid.
public struct TrimRange: Equatable {
    public static let minimumLength: Double = 0.5
    private static let epsilon: Double = 0.01

    public let duration: Double
    public private(set) var start: Double
    public private(set) var end: Double

    public init(duration: Double) {
        self.duration = max(0, duration)
        self.start = 0
        self.end = self.duration
    }

    public var length: Double { end - start }

    public var isFullRange: Bool {
        start <= Self.epsilon && end >= duration - Self.epsilon
    }

    public var canTrim: Bool {
        !isFullRange && length >= min(Self.minimumLength, duration)
    }

    public mutating func setStart(_ value: Double) {
        let latest = max(0, end - min(Self.minimumLength, duration))
        start = min(max(0, value), latest)
    }

    public mutating func setEnd(_ value: Double) {
        let earliest = min(duration, start + min(Self.minimumLength, duration))
        end = max(min(duration, value), earliest)
    }

    public mutating func reset() {
        start = 0
        end = duration
    }
}

public enum DurationFormatter {
    /// "0:05", "12:34", "1:02:03".
    public static func string(seconds: Double) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds.rounded(.down) : 0))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}
