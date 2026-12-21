import CoreGraphics
import Foundation

/// Timeline edits on a list of zoom segments kept in time order and never overlapping.
public enum ZoomEditing {
    public static let minimumLength = 0.5
    public static let defaultLength = 2.5

    public static func sorted(_ segments: [ZoomSegment]) -> [ZoomSegment] {
        segments.sorted { $0.start < $1.start }
    }

    public static func segment(at time: Double, in segments: [ZoomSegment]) -> ZoomSegment? {
        segments.first { $0.contains(time) }
    }

    /// The empty stretch around time, between its neighbours or the ends of the recording; nil when time is inside a segment.
    public static func gap(at time: Double, in segments: [ZoomSegment], duration: Double) -> ClosedRange<Double>? {
        guard segment(at: time, in: segments) == nil, time >= 0, time <= duration else { return nil }
        let low = segments.filter { $0.end <= time }.map(\.end).max() ?? 0
        let high = segments.filter { $0.start >= time }.map(\.start).min() ?? duration
        return low...high
    }

    /// Adds a segment centred on time, shortened and shifted to fit the empty stretch there; nil when it can't fit.
    @discardableResult
    public static func insert(into segments: inout [ZoomSegment], at time: Double, duration: Double, depth: Double,
                              focus: CGPoint? = nil, length: Double = defaultLength) -> ZoomSegment? {
        guard let gap = gap(at: time, in: segments, duration: duration), gap.upperBound - gap.lowerBound >= minimumLength else { return nil }
        let size = min(length, gap.upperBound - gap.lowerBound)
        let start = min(max(time - size / 2, gap.lowerBound), gap.upperBound - size)
        let segment = ZoomSegment(start: start, end: start + size, depth: depth, focus: focus)
        segments = sorted(segments + [segment])
        return segment
    }

    /// Moves a segment to start at `start`, stopping at its neighbours and the ends of the recording.
    public static func move(_ id: UUID, toStart start: Double, in segments: inout [ZoomSegment], duration: Double) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        let segment = segments[index]
        let (low, high) = bounds(around: index, in: segments, duration: duration)
        let clamped = min(max(start, low), max(low, high - segment.length))
        segments[index].start = clamped
        segments[index].end = clamped + segment.length
        segments[index].isAuto = false
    }

    public static func setStart(_ id: UUID, to time: Double, in segments: inout [ZoomSegment], duration: Double) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        let (low, _) = bounds(around: index, in: segments, duration: duration)
        segments[index].start = min(max(time, low), segments[index].end - minimumLength)
        segments[index].isAuto = false
    }

    public static func setEnd(_ id: UUID, to time: Double, in segments: inout [ZoomSegment], duration: Double) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        let (_, high) = bounds(around: index, in: segments, duration: duration)
        segments[index].end = max(min(time, high), segments[index].start + minimumLength)
        segments[index].isAuto = false
    }

    public static func setDepth(_ id: UUID, to depth: Double, in segments: inout [ZoomSegment]) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        segments[index].depth = min(max(depth, ZoomSegment.depthRange.lowerBound), ZoomSegment.depthRange.upperBound)
        segments[index].isAuto = false
    }

    public static func remove(_ id: UUID, from segments: inout [ZoomSegment]) {
        segments.removeAll { $0.id == id }
    }

    /// Replaces the untouched auto segments with `planned`, keeping every segment someone added or edited and
    /// dropping planned ones that would overlap them.
    public static func replaceAuto(in segments: [ZoomSegment], with planned: [ZoomSegment]) -> [ZoomSegment] {
        let kept = segments.filter { !$0.isAuto }
        let fresh = planned.filter { new in !kept.contains { $0.start < new.end && new.start < $0.end } }
        return sorted(kept + fresh)
    }

    private static func bounds(around index: Int, in segments: [ZoomSegment], duration: Double) -> (Double, Double) {
        let others = segments.enumerated().filter { $0.offset != index }.map(\.element)
        let segment = segments[index]
        let low = others.filter { $0.end <= segment.start + 1e-9 }.map(\.end).max() ?? 0
        let high = others.filter { $0.start >= segment.end - 1e-9 }.map(\.start).min() ?? duration
        return (low, high)
    }
}
