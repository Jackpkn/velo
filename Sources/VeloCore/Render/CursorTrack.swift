import Foundation

/// A smoothed, evenly resampled cursor path that can be queried at any time.
///
/// Raw pointer samples are jittery and irregular (they arrive only when the
/// mouse moves). We resample onto a fixed grid with a Gaussian-weighted average
/// so playback glides like Screen Studio's cursor, then interpolate linearly
/// between grid points for O(1) lookups while rendering each frame.
public struct CursorTrack: Equatable, Sendable {
    public static let gridRate = 60.0

    /// Positions on a fixed grid starting at `startTime`.
    private let xs: [Double]
    private let ys: [Double]
    public let startTime: Double

    public var isEmpty: Bool { xs.isEmpty }

    /// - Parameters:
    ///   - samples: Raw samples in any order.
    ///   - smoothing: Gaussian sigma in seconds. 0 disables smoothing (sample-and-hold
    ///     with linear interpolation); ~0.08 feels natural; higher is floatier.
    public init(samples: [CursorSample], smoothing: Double = 0.08) {
        let sorted = samples.sorted { $0.time < $1.time }
        guard let first = sorted.first, let last = sorted.last else {
            xs = []; ys = []; startTime = 0
            return
        }
        startTime = first.time
        let count = max(1, Int(((last.time - first.time) * Self.gridRate).rounded(.up)) + 1)
        var gx = [Double](repeating: 0, count: count)
        var gy = [Double](repeating: 0, count: count)

        // Step 1: sample-and-hold onto the grid (the pointer stays put between events).
        var cursor = 0
        for i in 0..<count {
            let t = first.time + Double(i) / Self.gridRate
            while cursor + 1 < sorted.count, sorted[cursor + 1].time <= t { cursor += 1 }
            gx[i] = sorted[cursor].x
            gy[i] = sorted[cursor].y
        }

        // Step 2: Gaussian smoothing over the grid.
        if smoothing > 0, count > 1 {
            let sigma = smoothing * Self.gridRate
            let radius = Int((sigma * 3).rounded(.up))
            let kernel = (-radius...radius).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
            func smooth(_ values: [Double]) -> [Double] {
                (0..<count).map { i in
                    var sum = 0.0, weight = 0.0
                    for (k, w) in kernel.enumerated() {
                        let j = i + k - radius
                        guard j >= 0, j < count else { continue }
                        sum += values[j] * w
                        weight += w
                    }
                    return sum / weight
                }
            }
            gx = smooth(gx)
            gy = smooth(gy)
        }
        xs = gx
        ys = gy
    }

    /// Smoothed position at `time` (clamped to the recorded range), or nil if empty.
    public func position(at time: Double) -> (x: Double, y: Double)? {
        guard !xs.isEmpty else { return nil }
        let index = (time - startTime) * Self.gridRate
        if index <= 0 { return (xs[0], ys[0]) }
        let lower = Int(index)
        if lower >= xs.count - 1 { return (xs[xs.count - 1], ys[ys.count - 1]) }
        let t = index - Double(lower)
        return (xs[lower] + (xs[lower + 1] - xs[lower]) * t,
                ys[lower] + (ys[lower + 1] - ys[lower]) * t)
    }

    /// Instantaneous pointer velocity in normalized units per second.
    public func velocity(at time: Double) -> (dx: Double, dy: Double) {
        let dt = 0.025
        guard let a = position(at: time - dt), let b = position(at: time + dt) else {
            return (0, 0)
        }
        return ((b.x - a.x) / (2 * dt), (b.y - a.y) / (2 * dt))
    }
}
