import CoreGraphics
import CoreMedia
import Foundation

/// Accessibility metadata for a clicked UI control (`AXUIElement`).
public struct UIElementInfo: Codable, Equatable, Sendable {
    public var role: String
    public var title: String?
    public var identifier: String?
    public var valuePreview: String?

    public init(role: String, title: String? = nil, identifier: String? = nil, valuePreview: String? = nil) {
        self.role = role
        self.title = title
        self.identifier = identifier
        self.valuePreview = valuePreview
    }

    /// Concise human/agent label such as `AXButton "Save"` or `AXTextField (#email)`.
    public var displayLabel: String {
        var parts = [role]
        if let title, !title.isEmpty {
            parts.append("\"\(title)\"")
        } else if let identifier, !identifier.isEmpty {
            parts.append("(#\(identifier))")
        } else if let valuePreview, !valuePreview.isEmpty {
            parts.append("\"\(valuePreview)\"")
        }
        return parts.joined(separator: " ")
    }
}

/// A keyboard shortcut or key press captured in output-file time.
public struct KeystrokeEvent: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var time: Double
    public var duration: Double
    public var label: String
    public var isShortcut: Bool

    public init(
        id: UUID = UUID(),
        time: Double,
        duration: Double = 1.1,
        label: String,
        isShortcut: Bool = false
    ) {
        self.id = id
        self.time = time
        self.duration = duration
        self.label = label
        self.isShortcut = isShortcut
    }

    public func isActive(at t: Double) -> Bool {
        t >= time && t <= time + duration
    }
}

/// A named section bookmark placed during recording or editing.
public struct ChapterMarker: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var time: Double
    public var title: String

    public init(id: UUID = UUID(), time: Double, title: String) {
        self.id = id
        self.time = time
        self.title = title
    }
}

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
    public var targetElement: UIElementInfo?

    public init(
        time: Double,
        x: Double,
        y: Double,
        kind: Kind,
        targetElement: UIElementInfo? = nil
    ) {
        self.time = time
        self.x = x
        self.y = y
        self.kind = kind
        self.targetElement = targetElement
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

/// Active application / window / browser URL observed at an instant in output-file time.
public struct ContextSample: Codable, Equatable, Sendable {
    public var time: Double
    public var appName: String
    public var bundleID: String?
    public var windowTitle: String?
    public var url: String?

    public init(
        time: Double,
        appName: String,
        bundleID: String? = nil,
        windowTitle: String? = nil,
        url: String? = nil
    ) {
        self.time = time
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.url = url
    }

    /// Compares the metadata fields ignoring timestamp, used to drop duplicate transitions.
    public func sameDestination(as other: ContextSample) -> Bool {
        appName == other.appName && bundleID == other.bundleID
            && windowTitle == other.windowTitle && url == other.url
    }
}

/// Sidecar document stored next to every recording (`<name>.velo.json`).
///
/// Version history:
///  1. clicks only
///  2. adds the cursor path and whether the system cursor was hidden during capture
///  3. adds the active app / window title / URL context timeline for AI agent prompts
public struct InteractionLog: Codable, Equatable, Sendable {
    public static let currentVersion = 4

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
    public var contextTimeline: [ContextSample]
    public var keystrokes: [KeystrokeEvent]
    public var chapters: [ChapterMarker]

    public init(
        captureSize: CGSize,
        duration: Double,
        events: [InteractionEvent],
        cursor: [CursorSample] = [],
        systemCursorHidden: Bool = false,
        contextTimeline: [ContextSample] = [],
        keystrokes: [KeystrokeEvent] = [],
        chapters: [ChapterMarker] = []
    ) {
        self.version = Self.currentVersion
        self.captureWidth = Double(captureSize.width)
        self.captureHeight = Double(captureSize.height)
        self.duration = duration
        self.events = events
        self.cursor = cursor
        self.systemCursorHidden = systemCursorHidden
        self.contextTimeline = contextTimeline
        self.keystrokes = keystrokes
        self.chapters = chapters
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
        contextTimeline = try c.decodeIfPresent([ContextSample].self, forKey: .contextTimeline) ?? []
        keystrokes = try c.decodeIfPresent([KeystrokeEvent].self, forKey: .keystrokes) ?? []
        chapters = try c.decodeIfPresent([ChapterMarker].self, forKey: .chapters) ?? []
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
        copy.keystrokes = keystrokes
            .filter { ($0.time + $0.duration) >= start && $0.time <= end }
            .map { var k = $0; k.time -= start; return k }
        copy.chapters = chapters
            .filter { $0.time >= start && $0.time <= end }
            .map { var ch = $0; ch.time -= start; return ch }

        var rebasedContexts: [ContextSample] = []
        if var activeAtStart = contextTimeline.last(where: { $0.time <= start }) {
            activeAtStart.time = 0
            rebasedContexts.append(activeAtStart)
        }
        for context in contextTimeline where context.time > start && context.time <= end {
            var shifted = context
            shifted.time -= start
            if rebasedContexts.last?.sameDestination(as: shifted) != true {
                rebasedContexts.append(shifted)
            }
        }
        copy.contextTimeline = rebasedContexts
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
    public var targetElement: UIElementInfo?

    public init(
        hostTime: CMTime,
        location: CGPoint,
        kind: InteractionEvent.Kind,
        targetElement: UIElementInfo? = nil
    ) {
        self.hostTime = hostTime
        self.location = location
        self.kind = kind
        self.targetElement = targetElement
    }
}

/// A live keyboard press before timeline mapping.
public struct RawKeystrokeSample: Equatable {
    public var hostTime: CMTime
    public var label: String
    public var isShortcut: Bool
    public var duration: Double

    public init(hostTime: CMTime, label: String, isShortcut: Bool = false, duration: Double = 1.1) {
        self.hostTime = hostTime
        self.label = label
        self.isShortcut = isShortcut
        self.duration = duration
    }
}

/// A live chapter bookmark before timeline mapping.
public struct RawChapterMarker: Equatable {
    public var hostTime: CMTime
    public var title: String

    public init(hostTime: CMTime, title: String) {
        self.hostTime = hostTime
        self.title = title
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

/// An active app / window / URL observation before timeline mapping.
public struct RawContextSample: Equatable {
    public var hostTime: CMTime
    public var appName: String
    public var bundleID: String?
    public var windowTitle: String?
    public var url: String?

    public init(
        hostTime: CMTime,
        appName: String,
        bundleID: String? = nil,
        windowTitle: String? = nil,
        url: String? = nil
    ) {
        self.hostTime = hostTime
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.url = url
    }
}

public enum InteractionMapper {
    /// Converts raw observations into a log on the file's timeline. Clicks outside
    /// the captured region are dropped; cursor samples are kept (positions outside
    /// 0...1 tell the renderer the pointer left the frame). Anything inside a pause is dropped.
    public static func makeLog(
        from raw: [RawInteraction],
        cursor rawCursor: [RawCursorSample] = [],
        contexts rawContexts: [RawContextSample] = [],
        keystrokes rawKeystrokes: [RawKeystrokeSample] = [],
        chapters rawChapters: [RawChapterMarker] = [],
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
            return InteractionEvent(
                time: time.seconds,
                x: x,
                y: y,
                kind: interaction.kind,
                targetElement: interaction.targetElement
            )
        }

        let cursor: [CursorSample] = rawCursor.compactMap { sample in
            guard let time = timeline.outputTime(for: sample.hostTime) else { return nil }
            let (x, y) = normalize(sample.location)
            return CursorSample(time: time.seconds, x: x, y: y)
        }

        var contexts: [ContextSample] = []
        for rawContext in rawContexts {
            guard let time = timeline.outputTime(for: rawContext.hostTime) else { continue }
            let sample = ContextSample(
                time: time.seconds,
                appName: rawContext.appName,
                bundleID: rawContext.bundleID,
                windowTitle: rawContext.windowTitle,
                url: rawContext.url
            )
            if contexts.last?.sameDestination(as: sample) != true {
                contexts.append(sample)
            }
        }

        let keystrokes: [KeystrokeEvent] = rawKeystrokes.compactMap { rawKey in
            guard let time = timeline.outputTime(for: rawKey.hostTime) else { return nil }
            return KeystrokeEvent(
                time: time.seconds,
                duration: rawKey.duration,
                label: rawKey.label,
                isShortcut: rawKey.isShortcut
            )
        }

        let chapters: [ChapterMarker] = rawChapters.compactMap { rawChapter in
            guard let time = timeline.outputTime(for: rawChapter.hostTime) else { return nil }
            return ChapterMarker(time: time.seconds, title: rawChapter.title)
        }

        return InteractionLog(
            captureSize: captureRect.size,
            duration: duration,
            events: events,
            cursor: cursor,
            systemCursorHidden: systemCursorHidden,
            contextTimeline: contexts,
            keystrokes: keystrokes,
            chapters: chapters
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
