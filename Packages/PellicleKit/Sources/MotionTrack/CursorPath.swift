import CoreGraphics
import Foundation

/// A cursor track resampled on an even grid, optionally smoothed, for fast lookups while rendering frames.
/// Smoothing runs a critically damped spring forwards and then backwards over the whole track, so the path
/// is smooth without trailing behind the pointer, and it is pulled back onto the real position at each click.
public struct CursorPath: Sendable {
    public static let rate = 120.0
    /// The grid never holds more points than this; a longer track is sampled more coarsely instead.
    public static let maxCount = 2_000_000

    public let start: Double
    /// Grid points a second: `rate`, or fewer for a track too long to fit `maxCount` at it.
    public let rate: Double
    private let xs: [Double]
    private let ys: [Double]
    private let shapes: [Int]

    /// smoothTime is in seconds; 0 follows the recorded samples as they are.
    public init(track: CursorTrack, smoothTime: Double, clickPull: Double = 0.07) {
        guard let first = track.times.first, let last = track.times.last, first.isFinite, last.isFinite, last >= first,
              track.xs.count == track.times.count, track.ys.count == track.times.count,
              track.shapeIndices.count == track.times.count else {
            start = 0
            rate = Self.rate
            xs = []
            ys = []
            shapes = []
            return
        }
        start = first
        let span = last - first
        let rate = min(Self.rate, Double(Self.maxCount - 1) / max(span, 1 / Self.rate))
        self.rate = rate
        let count = Int(min(span * rate, Double(Self.maxCount - 1)).rounded(.down)) + 1
        var xs = [Double](repeating: 0, count: count)
        var ys = [Double](repeating: 0, count: count)
        var shapes = [Int](repeating: -1, count: count)
        var source = 0
        for index in 0..<count {
            let time = first + Double(index) / rate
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
            xs = Self.smoothed(xs, smoothTime: smoothTime, rate: rate)
            ys = Self.smoothed(ys, smoothTime: smoothTime, rate: rate)
            if clickPull > 0, clickPull.isFinite {
                let reach = Int(min(clickPull * 3 * rate, Double(count)).rounded(.up))
                for click in track.clicks {
                    let center = (click.time - first) * rate
                    // Checked as a Double first: a click far off the grid, or no time at all, has nothing to pull.
                    guard center.isFinite, center > Double(-reach), center < Double(count + reach) else { continue }
                    let low = max(0, Int(center) - reach), high = min(count - 1, Int(center) + reach)
                    guard low <= high else { continue }
                    for index in low...high {
                        let distance = (Double(index) - center) / rate / clickPull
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
    public var end: Double { start + Double(max(xs.count - 1, 0)) / rate }
    public var count: Int { xs.count }

    /// Where the pointer is at time, holding the first and last positions beyond the track; nil for an empty track.
    public func position(at time: Double) -> CGPoint? {
        guard !xs.isEmpty else { return nil }
        let exact = gridIndex(at: time, count: xs.count)
        let low = Int(exact.rounded(.down))
        let high = min(low + 1, xs.count - 1)
        let t = exact - Double(low)
        return CGPoint(x: xs[low] + (xs[high] - xs[low]) * t, y: ys[low] + (ys[high] - ys[low]) * t)
    }

    /// The shape index showing at time, or -1 when it's unknown.
    public func shape(at time: Double) -> Int {
        guard !shapes.isEmpty, !time.isNaN else { return -1 }
        return shapes[Int(gridIndex(at: time, count: shapes.count).rounded())]
    }

    /// Where time falls on the grid, held inside it; a time that isn't a number reads as the start.
    private func gridIndex(at time: Double, count: Int) -> Double {
        let exact = (time - start) * rate
        guard !exact.isNaN else { return 0 }
        return min(max(exact, 0), Double(count - 1))
    }

    /// Forwards then backwards, so the two lags cancel out.
    static func smoothed(_ values: [Double], smoothTime: Double, rate: Double = CursorPath.rate) -> [Double] {
        let forward = spring(values, smoothTime: smoothTime, rate: rate)
        return spring(forward.reversed(), smoothTime: smoothTime, rate: rate).reversed()
    }

    /// A critically damped spring chasing each value in turn, stepped at the grid rate.
    private static func spring(_ values: [Double], smoothTime: Double, rate: Double) -> [Double] {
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
