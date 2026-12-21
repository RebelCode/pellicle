import CoreGraphics
import Foundation

/// A stretch of a recording that zooms in, easing in at its start and out at its end. A segment with no
/// focus point follows the cursor.
public struct ZoomSegment: Codable, Equatable, Identifiable, Sendable {
    public static let depthRange = 1.25...4.0

    public var id: UUID
    public var start: Double
    public var end: Double
    public var depth: Double
    public var focusX: Double?
    public var focusY: Double?
    /// Made by the auto-zoom planner and not touched since, so planning again may replace it.
    public var isAuto: Bool

    public init(id: UUID = UUID(), start: Double, end: Double, depth: Double, focus: CGPoint? = nil, isAuto: Bool = false) {
        self.id = id
        self.start = start
        self.end = end
        self.depth = min(max(depth, Self.depthRange.lowerBound), Self.depthRange.upperBound)
        focusX = focus.map { Double($0.x) }
        focusY = focus.map { Double($0.y) }
        self.isAuto = isAuto
    }

    public var length: Double { end - start }

    public var focus: CGPoint? {
        guard let focusX, let focusY else { return nil }
        return CGPoint(x: focusX, y: focusY)
    }

    public func contains(_ time: Double) -> Bool { time >= start && time <= end }
}

/// How far in the picture is zoomed and where it's centred, as fractions of the frame from its top-left corner.
public struct ZoomState: Equatable, Sendable {
    public static let none = ZoomState(scale: 1, centerX: 0.5, centerY: 0.5)

    public var scale: Double
    public var centerX: Double
    public var centerY: Double

    public init(scale: Double, centerX: Double, centerY: Double) {
        self.scale = scale
        self.centerX = centerX
        self.centerY = centerY
    }

    public var isZoomed: Bool { scale > 1.0001 }

    /// The part of the frame that fills the picture, kept inside the frame, from its top-left corner.
    public var cropRect: CGRect {
        let scale = max(self.scale, 1)
        let size = 1 / scale
        let x = min(max(centerX - size / 2, 0), 1 - size)
        let y = min(max(centerY - size / 2, 0), 1 - size)
        return CGRect(x: x, y: y, width: size, height: size)
    }
}

public enum ZoomTimeline {
    /// Seconds a zoom takes to ease in, and again to ease out.
    public static let ramp = 0.6
    /// Segments closer than this pan from one to the next instead of zooming out and back in between them.
    public static let bridge = 1.2

    /// The zoom at time. `follow` gives the camera's target for segments that follow the cursor.
    public static func state(at time: Double, segments: [ZoomSegment], follow: (Double) -> CGPoint?) -> ZoomState {
        let sorted = segments.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        guard let run = runs(sorted).first(where: { time >= $0[0].start && time <= $0[$0.count - 1].end }) else { return .none }
        let runStart = run[0].start, runEnd = run[run.count - 1].end
        let ramp = min(Self.ramp, (runEnd - runStart) / 2)
        let envelope = ramp > 0 ? min(ease((time - runStart) / ramp), ease((runEnd - time) / ramp)) : 0

        let target = target(at: time, run: run, follow: follow)
        return ZoomState(scale: 1 + (target.depth - 1) * envelope, centerX: target.x, centerY: target.y)
    }

    /// Groups of segments that bridge into each other.
    static func runs(_ sorted: [ZoomSegment]) -> [[ZoomSegment]] {
        var runs: [[ZoomSegment]] = []
        for segment in sorted {
            if let last = runs.last?.last, segment.start - last.end < bridge {
                runs[runs.count - 1].append(segment)
            } else {
                runs.append([segment])
            }
        }
        return runs
    }

    private static func target(at time: Double, run: [ZoomSegment], follow: (Double) -> CGPoint?) -> (depth: Double, x: Double, y: Double) {
        func value(_ segment: ZoomSegment) -> (depth: Double, x: Double, y: Double) {
            let point = segment.focus ?? follow(time) ?? CGPoint(x: 0.5, y: 0.5)
            return (segment.depth, Double(point.x), Double(point.y))
        }
        var current = value(run[0])
        for index in run.indices.dropLast() {
            let from = run[index], to = run[index + 1]
            let half = min(ramp / 2, from.length / 2, to.length / 2)
            let low = from.end - half, high = to.start + half
            if time < low { return current }
            let next = value(to)
            guard time <= high, high > low else {
                current = next
                continue
            }
            let t = ease((time - low) / (high - low))
            return (current.depth + (next.depth - current.depth) * t, current.x + (next.x - current.x) * t, current.y + (next.y - current.y) * t)
        }
        return current
    }

    /// Cubic ease in and out, clamped to 0...1.
    public static func ease(_ value: Double) -> Double {
        let t = min(max(value, 0), 1)
        return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }
}
