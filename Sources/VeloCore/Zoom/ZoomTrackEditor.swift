import Foundation

/// Editing operations on a list of zoom segments, used by the timeline UI.
///
/// Invariants kept by every operation:
///  * segments are sorted and never overlap
///  * every segment lies within `0...duration`
///  * every segment is at least `minimumLength` long
///  * zoom-in/out transitions shrink proportionally on short segments
///    so a segment is never "all transition"
public struct ZoomTrackEditor: Equatable, Sendable {
    public static let minimumLength = 0.8
    public static let defaultLength = 3.0

    public private(set) var segments: [ZoomSegment]
    public let duration: Double
    public let transition: Double

    public init(segments: [ZoomSegment], duration: Double, transition: Double = ZoomSettings().transition) {
        self.duration = max(0, duration)
        self.transition = transition
        self.segments = segments.sorted { $0.start < $1.start }
    }

    // MARK: - Operations

    /// Inserts a segment centred on `time` in the free space around it.
    /// Returns the new index, or nil if there's no room.
    @discardableResult
    public mutating func add(at time: Double, x: Double = 0.5, y: Double = 0.5) -> Int? {
        let (lower, upper) = freeSpace(around: time)
        guard upper - lower >= Self.minimumLength else { return nil }

        let length = min(Self.defaultLength, upper - lower)
        let start = min(max(lower, time - length / 2), upper - length)
        let focusTime = min(max(time, start), start + length)
        let segment = makeSegment(start: start, end: start + length,
                                  focuses: [.init(time: focusTime, x: x, y: y)])
        let index = segments.firstIndex { $0.start > start } ?? segments.count
        segments.insert(segment, at: index)
        return index
    }

    public mutating func remove(at index: Int) {
        guard segments.indices.contains(index) else { return }
        segments.remove(at: index)
    }

    /// Moves a segment so it begins at `start`, keeping its length, clamped between neighbours.
    public mutating func move(_ index: Int, toStart start: Double) {
        guard segments.indices.contains(index) else { return }
        let segment = segments[index]
        let (lower, upper) = bounds(excluding: index)
        let clamped = min(max(lower, start), upper - segment.length)
        let delta = clamped - segment.start
        segments[index] = makeSegment(
            start: clamped,
            end: clamped + segment.length,
            focuses: segment.focuses.map { .init(time: $0.time + delta, x: $0.x, y: $0.y) }
        )
    }

    /// Changes a segment's outer bounds. Pass nil to keep an edge.
    public mutating func resize(_ index: Int, start: Double? = nil, end: Double? = nil) {
        guard segments.indices.contains(index) else { return }
        let segment = segments[index]
        let (lower, upper) = bounds(excluding: index)
        var newStart = min(max(lower, start ?? segment.start), upper - Self.minimumLength)
        var newEnd = max(min(upper, end ?? segment.end), lower + Self.minimumLength)
        if newEnd - newStart < Self.minimumLength {
            if start != nil { newStart = newEnd - Self.minimumLength } else { newEnd = newStart + Self.minimumLength }
        }
        let focuses = segment.focuses.map { focus in
            ZoomSegment.Focus(time: min(max(focus.time, newStart), newEnd), x: focus.x, y: focus.y)
        }
        segments[index] = makeSegment(start: newStart, end: newEnd, focuses: focuses)
    }

    /// Points the whole segment at one spot (replaces any click-following pans).
    public mutating func setFocus(_ index: Int, x: Double, y: Double) {
        guard segments.indices.contains(index) else { return }
        let segment = segments[index]
        let clampedX = min(max(x, 0), 1), clampedY = min(max(y, 0), 1)
        let time = segment.focuses.first?.time ?? segment.zoomInEnd
        segments[index].focuses = [.init(time: time, x: clampedX, y: clampedY)]
    }

    public func index(at time: Double) -> Int? {
        segments.firstIndex { $0.contains(time) }
    }

    // MARK: - Helpers

    private func makeSegment(start: Double, end: Double, focuses: [ZoomSegment.Focus]) -> ZoomSegment {
        // Short segments get proportionally shorter transitions, never more than 40% each.
        let t = min(transition, (end - start) * 0.4)
        return ZoomSegment(zoomInStart: start, zoomInEnd: start + t, zoomOutStart: end - t, zoomOutEnd: end, focuses: focuses)
    }

    /// Space available to segment `index` between its neighbours and the clip edges.
    private func bounds(excluding index: Int) -> (Double, Double) {
        let lower = index > 0 ? segments[index - 1].end : 0
        let upper = index + 1 < segments.count ? segments[index + 1].start : duration
        return (lower, upper)
    }

    /// The gap containing `time` (or the nearest gap if `time` is inside a segment).
    private func freeSpace(around time: Double) -> (Double, Double) {
        var lower = 0.0
        for segment in segments {
            if time < segment.start { return (lower, segment.start) }
            if time <= segment.end { return (segment.end, segments.first { $0.start > segment.end }?.start ?? duration) }
            lower = segment.end
        }
        return (lower, duration)
    }
}
