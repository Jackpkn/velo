import CoreGraphics
import CoreMedia
import Foundation

/// A single user interaction captured during a recording, in output-file time.
///
/// Coordinates are normalized to the captured content (0...1, top-left origin)
/// so they stay valid regardless of the export resolution.
public struct InteractionEvent: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case leftClick
        case rightClick
    }

    public var time: Double
    public var x: Double
    public var y: Double
    public var kind: Kind

    public init(time: Double, x: Double, y: Double, kind: Kind) {
        self.time = time
        self.x = x
        self.y = y
        self.kind = kind
    }
}

/// Pointer position at an instant, normalized like `InteractionEvent`.
/// Values outside 0...1 mean the pointer was outside the captured region.
public struct CursorSample: Codable, Equatable, Sendable {
    public var time: Double
    public var x: Double
    public var y: Double

    public init(time: Double, x: Double, y: Double) {
        self.time = time
        self.x = x
        self.y = y
    }
}

/// Sidecar document stored next to every recording (`<name>.velo.json`).
///
/// Version history:
///  1. clicks only
///  2. adds the cursor path and whether the system cursor was hidden during capture
public struct InteractionLog: Codable, Equatable, Sendable {
    public static let currentVersion = 2

    public var version: Int
    /// Size of the captured region in points.
    public var captureWidth: Double
    public var captureHeight: Double
    public var duration: Double
    public var events: [InteractionEvent]
    public var cursor: [CursorSample]
    /// True when the recording was made without the system cursor, so the editor
    /// should draw one (otherwise the video would have no pointer at all).
    public var systemCursorHidden: Bool

    public init(
        captureSize: CGSize,
        duration: Double,
        events: [InteractionEvent],
        cursor: [CursorSample] = [],
        systemCursorHidden: Bool = false
    ) {
        self.version = Self.currentVersion
        self.captureWidth = Double(captureSize.width)
        self.captureHeight = Double(captureSize.height)
        self.duration = duration
        self.events = events
        self.cursor = cursor
        self.systemCursorHidden = systemCursorHidden
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        captureWidth = try c.decode(Double.self, forKey: .captureWidth)
        captureHeight = try c.decode(Double.self, forKey: .captureHeight)
        duration = try c.decode(Double.self, forKey: .duration)
        events = try c.decodeIfPresent([InteractionEvent].self, forKey: .events) ?? []
        cursor = try c.decodeIfPresent([CursorSample].self, forKey: .cursor) ?? []
        systemCursorHidden = try c.decodeIfPresent(Bool.self, forKey: .systemCursorHidden) ?? false
    }

    /// Re-bases the log onto a trimmed clip spanning `start...end` of the original.
    public func trimmed(start: Double, end: Double) -> InteractionLog {
        var copy = self
        copy.duration = max(0, end - start)
        copy.events = events
            .filter { $0.time >= start && $0.time <= end }
            .map { var e = $0; e.time -= start; return e }
        copy.cursor = cursor
            .filter { $0.time >= start && $0.time <= end }
            .map { var s = $0; s.time -= start; return s }
        return copy
    }

    public func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public static func read(from url: URL) throws -> InteractionLog {
        try JSONDecoder().decode(InteractionLog.self, from: Data(contentsOf: url))
    }
}

/// An interaction as observed live, before it is mapped to file time.
public struct RawInteraction: Equatable {
    public var hostTime: CMTime
    /// Global screen location in points, top-left origin (Quartz coordinates).
    public var location: CGPoint
    public var kind: InteractionEvent.Kind

    public init(hostTime: CMTime, location: CGPoint, kind: InteractionEvent.Kind) {
        self.hostTime = hostTime
        self.location = location
        self.kind = kind
    }
}

/// A pointer position as observed live (global Quartz points, host clock).
public struct RawCursorSample: Equatable {
    public var hostTime: CMTime
    public var location: CGPoint

    public init(hostTime: CMTime, location: CGPoint) {
        self.hostTime = hostTime
        self.location = location
    }
}

public enum InteractionMapper {
    /// Converts raw observations into a log on the file's timeline. Clicks outside
    /// the captured region are dropped; cursor samples are kept (positions outside
    /// 0...1 tell the renderer the pointer left the frame). Anything inside a pause is dropped.
    public static func makeLog(
        from raw: [RawInteraction],
        cursor rawCursor: [RawCursorSample] = [],
        timeline: RecordingTimeline,
        captureRect: CGRect,
        duration: Double,
        systemCursorHidden: Bool = false
    ) -> InteractionLog {
        guard captureRect.width > 0, captureRect.height > 0 else {
            return InteractionLog(captureSize: captureRect.size, duration: duration, events: [])
        }

        func normalize(_ p: CGPoint) -> (Double, Double) {
            (Double((p.x - captureRect.minX) / captureRect.width),
             Double((p.y - captureRect.minY) / captureRect.height))
        }

        let events: [InteractionEvent] = raw.compactMap { interaction in
            // Inclusive on all edges: CGRect.contains excludes maxX/maxY, which
            // would silently drop clicks on the last row/column of pixels.
            let p = interaction.location
            guard p.x >= captureRect.minX, p.x <= captureRect.maxX,
                  p.y >= captureRect.minY, p.y <= captureRect.maxY,
                  let time = timeline.outputTime(for: interaction.hostTime)
            else { return nil }
            let (x, y) = normalize(p)
            return InteractionEvent(time: time.seconds, x: x, y: y, kind: interaction.kind)
        }

        let cursor: [CursorSample] = rawCursor.compactMap { sample in
            guard let time = timeline.outputTime(for: sample.hostTime) else { return nil }
            let (x, y) = normalize(sample.location)
            return CursorSample(time: time.seconds, x: x, y: y)
        }

        return InteractionLog(
            captureSize: captureRect.size,
            duration: duration,
            events: events,
            cursor: cursor,
            systemCursorHidden: systemCursorHidden
        )
    }
}

public enum ScreenGeometry {
    /// AppKit reports global points with a bottom-left origin on the primary
    /// display; ScreenCaptureKit and Quartz use top-left. Converts the former to the latter.
    public static func quartzPoint(fromCocoa point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    /// Same conversion for rectangles.
    public static func quartzRect(fromCocoa rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}
