import Foundation

/// When the cursor rests long enough to fade out, for "hide when idle". The track's moves and clicks are folded
/// into stretches of activity once; looking up a time is then a binary search.
public struct CursorIdle: Sendable {
    /// Seconds the pointer has to rest before it starts to fade.
    public static let delay = 1.5
    public static let fadeOut = 0.35
    /// The cursor is back at full strength this long after it starts moving again.
    public static let fadeIn = 0.12
    /// Movement under this, as a fraction of the area, is a resting hand rather than a move: a few points on a laptop screen.
    public static let stillness = 0.005

    /// Stretches where the pointer moved or clicked, with gaps shorter than the delay merged away.
    public let active: [ClosedRange<Double>]

    public init(track: CursorTrack) {
        var times = [Double]()
        if let first = track.times.first { times.append(first) }
        var anchor = (x: track.xs.first ?? 0, y: track.ys.first ?? 0)
        for index in track.times.indices.dropFirst() {
            let dx = track.xs[index] - anchor.x, dy = track.ys[index] - anchor.y
            guard dx * dx + dy * dy > Self.stillness * Self.stillness else { continue }
            anchor = (track.xs[index], track.ys[index])
            // The move began after the last sample that was still resting.
            times.append(track.times[index - 1])
            times.append(track.times[index])
        }
        times.append(contentsOf: track.clicks.map(\.time))
        times.sort()
        var active: [ClosedRange<Double>] = []
        for time in times where time.isFinite {
            if let last = active.last, time - last.upperBound <= Self.delay {
                active[active.count - 1] = last.lowerBound...max(last.upperBound, time)
            } else {
                active.append(time...time)
            }
        }
        self.active = active
    }

    /// 1 while the cursor shows, 0 while it's hidden, in between while it fades.
    public func opacity(at time: Double) -> Double {
        guard !active.isEmpty, time.isFinite else { return 1 }
        // The last stretch that started at or before time.
        var low = 0, high = active.count
        while low < high {
            let mid = (low + high) / 2
            if active[mid].lowerBound <= time { low = mid + 1 } else { high = mid }
        }
        var opacity = 0.0
        if low > 0 {
            let since = time - active[low - 1].upperBound
            opacity = since <= Self.delay ? 1 : max(0, 1 - (since - Self.delay) / Self.fadeOut)
        }
        if low < active.count {
            let until = active[low].lowerBound - time
            opacity = max(opacity, max(0, 1 - until / Self.fadeIn))
        }
        return opacity
    }
}
