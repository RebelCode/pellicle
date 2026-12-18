import Foundation

/// The kept part of a clip, in seconds. The ends never cross and never get closer than minimumLength.
public struct TrimRange: Equatable, Sendable {
    public let duration: Double
    public let minimumLength: Double
    public private(set) var start: Double
    public private(set) var end: Double

    public init(duration: Double, minimumLength: Double = 0.1) {
        let duration = duration.isFinite ? max(0, duration) : 0
        self.duration = duration
        self.minimumLength = min(max(0, minimumLength), duration)
        start = 0
        end = duration
    }

    public var length: Double { end - start }

    /// True when nothing has been cut, allowing for a frame's worth of rounding at either end.
    public func isFullLength(tolerance: Double = 0.001) -> Bool {
        start <= tolerance && end >= duration - tolerance
    }

    public mutating func setStart(_ value: Double) {
        start = min(max(0, value), end - minimumLength)
    }

    public mutating func setEnd(_ value: Double) {
        end = max(min(duration, value), start + minimumLength)
    }

    public mutating func reset() {
        start = 0
        end = duration
    }

    /// The nearest time inside the kept range.
    public func clamp(_ time: Double) -> Double {
        min(max(time, start), end)
    }

    public func contains(_ time: Double) -> Bool {
        time >= start && time <= end
    }

    /// Rounds a time to the nearest frame boundary so cuts land on whole frames.
    public static func snap(_ time: Double, frameRate: Double) -> Double {
        guard frameRate > 0, time.isFinite else { return time }
        return (time * frameRate).rounded() / frameRate
    }
}

/// Maps between clip time and horizontal position on a timeline strip.
public struct TimelineScale: Equatable, Sendable {
    public var minX: Double
    public var width: Double
    public var duration: Double

    public init(minX: Double, width: Double, duration: Double) {
        self.minX = minX
        self.width = max(0, width)
        self.duration = max(0, duration)
    }

    public var maxX: Double { minX + width }

    public func x(for time: Double) -> Double {
        guard duration > 0 else { return minX }
        return minX + min(max(time / duration, 0), 1) * width
    }

    public func time(at x: Double) -> Double {
        guard width > 0 else { return 0 }
        return min(max((x - minX) / width, 0), 1) * duration
    }

    /// How many thumbnails of the given width cover the strip, at least one.
    public func thumbnailCount(thumbnailWidth: Double) -> Int {
        guard thumbnailWidth > 0, width > 0 else { return 1 }
        return max(1, Int((width / thumbnailWidth).rounded(.up)))
    }

    /// The time at the middle of each of count equal slots.
    public func thumbnailTimes(count: Int) -> [Double] {
        guard count > 0, duration > 0 else { return [] }
        let slot = duration / Double(count)
        return (0..<count).map { slot * (Double($0) + 0.5) }
    }
}
