import CoreGraphics
import Foundation

/// A cursor track resampled on an even grid, optionally smoothed, for fast lookups while rendering frames.
/// Smoothing runs a critically damped spring forwards and then backwards over the whole track, so the path
/// is smooth without trailing behind the pointer, and it is pulled back onto the real position at each click.
public struct CursorPath: Sendable {
    public static let rate = 120.0

    public let start: Double
    private let xs: [Double]
    private let ys: [Double]
    private let shapes: [Int]

    /// smoothTime is in seconds; 0 follows the recorded samples as they are.
    public init(track: CursorTrack, smoothTime: Double, clickPull: Double = 0.07) {
        guard let first = track.times.first, let last = track.times.last else {
            start = 0
            xs = []
            ys = []
            shapes = []
            return
        }
        start = first
        let count = Int(((last - first) * Self.rate).rounded(.down)) + 1
        var xs = [Double](repeating: 0, count: count)
        var ys = [Double](repeating: 0, count: count)
        var shapes = [Int](repeating: -1, count: count)
        var source = 0
        for index in 0..<count {
            let time = first + Double(index) / Self.rate
            while source + 1 < track.times.count && track.times[source + 1] <= time { source += 1 }
            let next = min(source + 1, track.times.count - 1)
            let span = track.times[next] - track.times[source]
            let t = span > 0 ? min(max((time - track.times[source]) / span, 0), 1) : 0
            xs[index] = track.xs[source] + (track.xs[next] - track.xs[source]) * t
            ys[index] = track.ys[source] + (track.ys[next] - track.ys[source]) * t
            shapes[index] = track.shapeIndices[source]
        }
        if smoothTime > 0 && count > 1 {
            let raw = (xs, ys)
            xs = Self.smoothed(xs, smoothTime: smoothTime)
            ys = Self.smoothed(ys, smoothTime: smoothTime)
            if clickPull > 0 {
                for click in track.clicks {
                    let center = (click.time - first) * Self.rate
                    let reach = Int((clickPull * 3 * Self.rate).rounded(.up))
                    let low = max(0, Int(center) - reach), high = min(count - 1, Int(center) + reach)
                    guard low <= high else { continue }
                    for index in low...high {
                        let distance = (Double(index) - center) / Self.rate / clickPull
                        let weight = exp(-distance * distance)
                        xs[index] += (raw.0[index] - xs[index]) * weight
                        ys[index] += (raw.1[index] - ys[index]) * weight
                    }
                }
            }
        }
        self.xs = xs
        self.ys = ys
        self.shapes = shapes
    }

    public var isEmpty: Bool { xs.isEmpty }
    public var end: Double { start + Double(max(xs.count - 1, 0)) / Self.rate }

    /// Where the pointer is at time, holding the first and last positions beyond the track; nil for an empty track.
    public func position(at time: Double) -> CGPoint? {
        guard !xs.isEmpty else { return nil }
        let exact = min(max((time - start) * Self.rate, 0), Double(xs.count - 1))
        let low = Int(exact.rounded(.down))
        let high = min(low + 1, xs.count - 1)
        let t = exact - Double(low)
        return CGPoint(x: xs[low] + (xs[high] - xs[low]) * t, y: ys[low] + (ys[high] - ys[low]) * t)
    }

    /// The shape index showing at time, or -1 when it's unknown.
    public func shape(at time: Double) -> Int {
        guard !shapes.isEmpty else { return -1 }
        let index = Int(min(max((time - start) * Self.rate, 0), Double(shapes.count - 1)).rounded())
        return shapes[index]
    }

    /// Forwards then backwards, so the two lags cancel out.
    static func smoothed(_ values: [Double], smoothTime: Double) -> [Double] {
        let forward = spring(values, smoothTime: smoothTime)
        return spring(forward.reversed(), smoothTime: smoothTime).reversed()
    }

    /// A critically damped spring chasing each value in turn, stepped at the grid rate.
    private static func spring(_ values: [Double], smoothTime: Double) -> [Double] {
        guard var current = values.first else { return [] }
        let omega = 2 / smoothTime
        let x = omega / rate
        let decay = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x)
        var velocity = 0.0
        var out = [Double]()
        out.reserveCapacity(values.count)
        for target in values {
            let change = current - target
            let temp = (velocity + omega * change) / rate
            velocity = (velocity - omega * temp) * decay
            current = target + (change + temp) * decay
            out.append(current)
        }
        return out
    }
}
