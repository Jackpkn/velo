import CoreGraphics
import CoreMedia
import Foundation

/// A single user interaction captured during a recording, in output-file time.
///
/// Coordinates are normalized to the captured content (0...1, top-left origin)
/// so they stay valid regardless of the export resolution. These events are the
/// foundation for future features like automatic zoom and click highlights.
public struct InteractionEvent: Codable, Equatable {
    public enum Kind: String, Codable {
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

/// Sidecar document stored next to every recording (`<name>.velo.json`).
public struct InteractionLog: Codable, Equatable {
    public static let currentVersion = 1

    public var version: Int
    /// Size of the captured region in points.
    public var captureWidth: Double
    public var captureHeight: Double
    public var duration: Double
    public var events: [InteractionEvent]

    public init(captureSize: CGSize, duration: Double, events: [InteractionEvent]) {
        self.version = Self.currentVersion
        self.captureWidth = Double(captureSize.width)
        self.captureHeight = Double(captureSize.height)
        self.duration = duration
        self.events = events
    }

    /// Re-bases the log onto a trimmed clip spanning `start...end` of the original.
    public func trimmed(start: Double, end: Double) -> InteractionLog {
        var copy = self
        copy.duration = max(0, end - start)
        copy.events = events
            .filter { $0.time >= start && $0.time <= end }
            .map { event in
                var shifted = event
                shifted.time = event.time - start
                return shifted
            }
        return copy
    }

    public func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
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

public enum InteractionMapper {
    /// Converts raw interactions into a log, dropping events outside the captured
    /// region or inside pauses.
    public static func makeLog(
        from raw: [RawInteraction],
        timeline: RecordingTimeline,
        captureRect: CGRect,
        duration: Double
    ) -> InteractionLog {
        let events: [InteractionEvent] = raw.compactMap { interaction in
            // Inclusive on all edges: CGRect.contains excludes maxX/maxY, which
            // would silently drop clicks on the last row/column of pixels.
            let p = interaction.location
            guard captureRect.width > 0, captureRect.height > 0,
                  p.x >= captureRect.minX, p.x <= captureRect.maxX,
                  p.y >= captureRect.minY, p.y <= captureRect.maxY,
                  let time = timeline.outputTime(for: interaction.hostTime)
            else { return nil }

            return InteractionEvent(
                time: time.seconds,
                x: Double((interaction.location.x - captureRect.minX) / captureRect.width),
                y: Double((interaction.location.y - captureRect.minY) / captureRect.height),
                kind: interaction.kind
            )
        }
        return InteractionLog(captureSize: captureRect.size, duration: duration, events: events)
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
