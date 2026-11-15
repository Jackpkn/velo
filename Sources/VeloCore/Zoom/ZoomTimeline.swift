import CoreGraphics
import Foundation

/// Tunables for automatic zoom.
public struct ZoomSettings: Codable, Equatable, Sendable {
    /// Magnification while zoomed in.
    public var scale: Double = 2.0
    /// Duration of the zoom-in / zoom-out animation.
    public var transition: Double = 0.7
    /// How long to stay zoomed after the last click of a burst.
    public var hold: Double = 1.6
    /// Clicks closer together than this stay in one zoom (the camera pans instead of zooming out).
    public var mergeGap: Double = 3.0
    /// Duration of a pan between two clicks inside one zoom.
    public var pan: Double = 0.6

    public static let supportedScales: [Double] = [1.5, 2.0, 2.5]

    public init() {}

    public init(scale: Double) {
        self.scale = scale
    }
}

/// Camera state at an instant: how much to magnify and where to look.
public struct ZoomState: Equatable, Sendable {
    public var scale: Double
    /// Focus point, normalized 0...1 with a top-left origin.
    public var focusX: Double
    public var focusY: Double

    public static let identity = ZoomState(scale: 1, focusX: 0.5, focusY: 0.5)

    public init(scale: Double, focusX: Double, focusY: Double) {
        self.scale = scale
        self.focusX = focusX
        self.focusY = focusY
    }

    /// The visible region in a frame of `size`, top-left origin. The rect is
    /// kept fully inside the frame so zooming near an edge never shows black bars.
    public func visibleRect(in size: CGSize) -> CGRect {
        let s = max(1, scale)
        let width = size.width / s
        let height = size.height / s
        let x = clamp(focusX * size.width - width / 2, 0, size.width - width)
        let y = clamp(focusY * size.height - height / 2, 0, size.height - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// One continuous zoom: ease in, follow clicks, ease out.
public struct ZoomSegment: Codable, Equatable, Sendable {
    public struct Focus: Codable, Equatable, Sendable {
        public var time: Double
        public var x: Double
        public var y: Double

        public init(time: Double, x: Double, y: Double) {
            self.time = time
            self.x = x
            self.y = y
        }
    }

    public var zoomInStart: Double
    public var zoomInEnd: Double
    public var zoomOutStart: Double
    public var zoomOutEnd: Double
    /// Click targets, chronological. The camera arrives at each one by its time.
    public var focuses: [Focus]

    public init(zoomInStart: Double, zoomInEnd: Double, zoomOutStart: Double, zoomOutEnd: Double, focuses: [Focus]) {
        self.zoomInStart = zoomInStart
        self.zoomInEnd = zoomInEnd
        self.zoomOutStart = zoomOutStart
        self.zoomOutEnd = zoomOutEnd
        self.focuses = focuses
    }

    /// Outer bounds: from the moment zoom-in begins until zoom-out completes.
    public var start: Double { zoomInStart }
    public var end: Double { zoomOutEnd }
    public var length: Double { zoomOutEnd - zoomInStart }

    public func contains(_ time: Double) -> Bool {
        time >= zoomInStart && time <= zoomOutEnd
    }
}

/// A planned set of zoom segments for a whole clip, queryable at any time.
public struct ZoomTimeline: Equatable, Sendable {
    public let settings: ZoomSettings
    public let segments: [ZoomSegment]

    public var isEmpty: Bool { segments.isEmpty }

    public init(settings: ZoomSettings, segments: [ZoomSegment]) {
        self.settings = settings
        self.segments = segments
    }

    /// Plans zooms from the clicks in `log`.
    public init(log: InteractionLog, settings: ZoomSettings = ZoomSettings()) {
        self.settings = settings
        self.segments = ZoomPlanner.plan(events: log.events, duration: log.duration, settings: settings)
    }

    public func state(at time: Double) -> ZoomState {
        guard let segment = segments.first(where: { $0.contains(time) }) else { return .identity }

        let progress: Double
        if time < segment.zoomInEnd {
            progress = easeInOut(fraction(time, segment.zoomInStart, segment.zoomInEnd))
        } else if time > segment.zoomOutStart {
            progress = 1 - easeInOut(fraction(time, segment.zoomOutStart, segment.zoomOutEnd))
        } else {
            progress = 1
        }

        let (x, y) = focus(in: segment, at: time)
        return ZoomState(scale: 1 + (settings.scale - 1) * progress, focusX: x, focusY: y)
    }

    private func focus(in segment: ZoomSegment, at time: Double) -> (Double, Double) {
        let focuses = segment.focuses
        guard var current = focuses.first else { return (0.5, 0.5) }

        for next in focuses.dropFirst() {
            // Pan toward `next` so we arrive exactly when it is clicked.
            let panStart = max(current.time, next.time - settings.pan)
            if time <= panStart { break }
            if time < next.time {
                let t = easeInOut(fraction(time, panStart, next.time))
                return (lerp(current.x, next.x, t), lerp(current.y, next.y, t))
            }
            current = next
        }
        return (current.x, current.y)
    }
}

public enum ZoomPlanner {
    public static func plan(events: [InteractionEvent], duration: Double, settings: ZoomSettings) -> [ZoomSegment] {
        guard settings.scale > 1, duration > 0 else { return [] }
        let clicks = events
            .filter { $0.time >= 0 && $0.time <= duration }
            .sorted { $0.time < $1.time }
        guard !clicks.isEmpty else { return [] }

        // 1. Group clicks into bursts.
        var bursts: [[InteractionEvent]] = []
        for click in clicks {
            if let last = bursts.last?.last, click.time - last.time <= settings.mergeGap {
                bursts[bursts.count - 1].append(click)
            } else {
                bursts.append([click])
            }
        }

        // 2. Turn each burst into a segment, merging any that would overlap.
        var segments: [ZoomSegment] = []
        for burst in bursts {
            let first = burst[0], last = burst[burst.count - 1]
            // Zoom finishes right as the first click happens, so viewers see it land.
            let inStart = max(0, first.time - settings.transition)
            let inEnd = min(duration, inStart + settings.transition)
            let outStart = min(duration, max(inEnd, last.time + settings.hold))
            let outEnd = min(duration, outStart + settings.transition)
            let focuses = burst.map { ZoomSegment.Focus(time: $0.time, x: $0.x, y: $0.y) }

            if let previous = segments.last, inStart <= previous.zoomOutEnd {
                segments[segments.count - 1].zoomOutStart = outStart
                segments[segments.count - 1].zoomOutEnd = outEnd
                segments[segments.count - 1].focuses += focuses
            } else {
                segments.append(ZoomSegment(
                    zoomInStart: inStart, zoomInEnd: inEnd,
                    zoomOutStart: outStart, zoomOutEnd: outEnd,
                    focuses: focuses
                ))
            }
        }
        return segments
    }
}

// MARK: - Math

private func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
    min(max(value, low), max(low, high))
}

private func fraction(_ value: Double, _ start: Double, _ end: Double) -> Double {
    guard end > start else { return 1 }
    return min(max((value - start) / (end - start), 0), 1)
}

private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
    a + (b - a) * t
}

/// Cubic ease-in-out: slow start, fast middle, slow end, which reads as camera motion.
func easeInOut(_ t: Double) -> Double {
    t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
}
