import CoreGraphics

public struct AspectRatio: Hashable, Sendable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public static let presets: [AspectRatio] = [
        AspectRatio(width: 1, height: 1),
        AspectRatio(width: 4, height: 3),
        AspectRatio(width: 3, height: 2),
        AspectRatio(width: 16, height: 9),
    ]

    public var label: String { "\(Int(width)):\(Int(height))" }

    /// Width over height, turned to match the orientation of `size`: 16:9 reads as 9:16 for a tall size.
    public func value(matching size: CGSize) -> Double {
        let wide = max(width / height, height / width)
        return size.height > size.width ? 1 / wide : wide
    }
}

/// A grip on a selection: a corner when both sides are set, an edge when one is.
public struct ResizeHandle: Hashable, Sendable {
    public enum Side: Hashable, Sendable {
        case min
        case max
    }

    public let x: Side?
    public let y: Side?

    public init(x: Side?, y: Side?) {
        self.x = x
        self.y = y
    }

    public static let corners: [ResizeHandle] = [
        ResizeHandle(x: .min, y: .min), ResizeHandle(x: .max, y: .min),
        ResizeHandle(x: .max, y: .max), ResizeHandle(x: .min, y: .max),
    ]

    public static let edges: [ResizeHandle] = [
        ResizeHandle(x: nil, y: .min), ResizeHandle(x: .max, y: nil),
        ResizeHandle(x: nil, y: .max), ResizeHandle(x: .min, y: nil),
    ]

    public var isCorner: Bool { x != nil && y != nil }

    public func point(in rect: CGRect) -> CGPoint {
        CGPoint(x: Self.coordinate(x, rect.minX, rect.midX, rect.maxX), y: Self.coordinate(y, rect.minY, rect.midY, rect.maxY))
    }

    private static func coordinate(_ side: Side?, _ low: CGFloat, _ middle: CGFloat, _ high: CGFloat) -> CGFloat {
        switch side {
        case .min: low
        case .max: high
        case nil: middle
        }
    }
}

/// Selection maths for the capture overlay. Works in any coordinate space where rects are normalised;
/// `aspect` is always width over height.
public enum SelectionGeometry {
    /// The rect dragged from `anchor` to `point`, kept inside `bounds`. With `fromCenter` the anchor is the middle.
    public static func drawn(from anchor: CGPoint, to point: CGPoint, aspect: Double?, fromCenter: Bool, within bounds: CGRect) -> CGRect {
        let anchor = clamp(anchor, to: bounds)
        var dx = point.x - anchor.x, dy = point.y - anchor.y
        if let aspect, aspect > 0 {
            let width = max(abs(dx), abs(dy) * aspect)
            dx = (dx < 0 ? -1 : 1) * width
            dy = (dy < 0 ? -1 : 1) * width / aspect
        }
        let rect = fromCenter
            ? CGRect(x: anchor.x - abs(dx), y: anchor.y - abs(dy), width: abs(dx) * 2, height: abs(dy) * 2)
            : CGRect(x: min(anchor.x, anchor.x + dx), y: min(anchor.y, anchor.y + dy), width: abs(dx), height: abs(dy))
        return fit(rect, pivot: anchor, within: bounds, keepingAspect: aspect != nil)
    }

    /// `start` with the sides of `handle` dragged to `point`. Dragging past the opposite side flips the rect.
    public static func resized(_ start: CGRect, handle: ResizeHandle, to point: CGPoint, aspect: Double?, fromCenter: Bool, within bounds: CGRect) -> CGRect {
        let point = clamp(point, to: bounds)
        let center = CGPoint(x: start.midX, y: start.midY)
        if handle.isCorner, let aspect {
            let anchor = fromCenter ? center : ResizeHandle(x: opposite(handle.x), y: opposite(handle.y)).point(in: start)
            return drawn(from: anchor, to: point, aspect: aspect, fromCenter: fromCenter, within: bounds)
        }
        let xs = span(start.minX, start.maxX, side: handle.x, to: point.x, center: center.x, fromCenter: fromCenter)
        let ys = span(start.minY, start.maxY, side: handle.y, to: point.y, center: center.y, fromCenter: fromCenter)
        var rect = CGRect(x: xs.lowerBound, y: ys.lowerBound, width: xs.upperBound - xs.lowerBound, height: ys.upperBound - ys.lowerBound)
        guard let aspect, aspect > 0 else { return rect.intersection(bounds).standardized }
        var pivot = center
        if handle.x != nil {
            rect = CGRect(x: rect.minX, y: center.y - rect.width / aspect / 2, width: rect.width, height: rect.width / aspect)
            if !fromCenter { pivot.x = handle.x == .max ? start.minX : start.maxX }
        } else {
            rect = CGRect(x: center.x - rect.height * aspect / 2, y: rect.minY, width: rect.height * aspect, height: rect.height)
            if !fromCenter { pivot.y = handle.y == .max ? start.minY : start.maxY }
        }
        return fit(rect, pivot: pivot, within: bounds, keepingAspect: true)
    }

    /// `rect` moved by `delta` and pushed back inside `bounds` without changing its size.
    public static func moved(_ rect: CGRect, by delta: CGVector, within bounds: CGRect) -> CGRect {
        let x = min(max(rect.minX + delta.dx, bounds.minX), max(bounds.minX, bounds.maxX - rect.width))
        let y = min(max(rect.minY + delta.dy, bounds.minY), max(bounds.minY, bounds.maxY - rect.height))
        return CGRect(x: x, y: y, width: min(rect.width, bounds.width), height: min(rect.height, bounds.height))
    }

    /// `rect` set to `size`, keeping its top-left corner in y-up coordinates (minX, maxY) where `bounds` allows.
    public static func sized(_ rect: CGRect, to size: CGSize, within bounds: CGRect) -> CGRect {
        let width = min(max(1, size.width.rounded()), bounds.width)
        let height = min(max(1, size.height.rounded()), bounds.height)
        return moved(CGRect(x: rect.minX, y: rect.maxY - height, width: width, height: height), by: .zero, within: bounds)
    }

    /// `rect` reshaped to `aspect` around its centre with about the same area, then fitted inside `bounds`.
    public static func reshaped(_ rect: CGRect, aspect: Double, within bounds: CGRect) -> CGRect {
        guard aspect > 0 else { return rect }
        let area = max(rect.width * rect.height, 1)
        var width = (area * aspect).squareRoot(), height = width / aspect
        let shrink = min(1, bounds.width / width, bounds.height / height)
        width *= shrink
        height *= shrink
        let centered = CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
        return moved(centered, by: .zero, within: bounds)
    }

    /// Edges rounded to whole units, so the rect matches the pixels a capture of it will hold.
    public static func snapped(_ rect: CGRect) -> CGRect {
        let minX = rect.minX.rounded(), minY = rect.minY.rounded()
        return CGRect(x: minX, y: minY, width: rect.maxX.rounded() - minX, height: rect.maxY.rounded() - minY)
    }

    /// The handle within `radius` of `point`, corners first, then anywhere along an edge.
    public static func handle(at point: CGPoint, in rect: CGRect, radius: CGFloat) -> ResizeHandle? {
        if let corner = ResizeHandle.corners.first(where: { distance($0.point(in: rect), point) <= radius }) {
            return corner
        }
        let insideX = point.x >= rect.minX - radius && point.x <= rect.maxX + radius
        let insideY = point.y >= rect.minY - radius && point.y <= rect.maxY + radius
        if insideY && abs(point.x - rect.minX) <= radius { return ResizeHandle(x: .min, y: nil) }
        if insideY && abs(point.x - rect.maxX) <= radius { return ResizeHandle(x: .max, y: nil) }
        if insideX && abs(point.y - rect.minY) <= radius { return ResizeHandle(x: nil, y: .min) }
        if insideX && abs(point.y - rect.maxY) <= radius { return ResizeHandle(x: nil, y: .max) }
        return nil
    }

    /// Keeps only the larger component of `delta`, for dragging along one axis.
    public static func axisLocked(_ delta: CGVector) -> CGVector {
        abs(delta.dx) >= abs(delta.dy) ? CGVector(dx: delta.dx, dy: 0) : CGVector(dx: 0, dy: delta.dy)
    }

    // MARK: Helpers

    private static func span(_ low: CGFloat, _ high: CGFloat, side: ResizeHandle.Side?, to value: CGFloat, center: CGFloat, fromCenter: Bool) -> ClosedRange<CGFloat> {
        guard let side else { return low...high }
        if fromCenter {
            let half = abs(value - center)
            return (center - half)...(center + half)
        }
        let fixed = side == .min ? high : low
        return min(fixed, value)...max(fixed, value)
    }

    private static func opposite(_ side: ResizeHandle.Side?) -> ResizeHandle.Side? {
        switch side {
        case .min: .max
        case .max: .min
        case nil: nil
        }
    }

    /// Shrinks `rect` towards `pivot` until it fits `bounds`, uniformly when the aspect must hold.
    private static func fit(_ rect: CGRect, pivot: CGPoint, within bounds: CGRect, keepingAspect: Bool) -> CGRect {
        guard keepingAspect else {
            let clipped = rect.intersection(bounds)
            return clipped.isNull ? CGRect(origin: pivot, size: .zero) : clipped
        }
        var scale: CGFloat = 1
        func limit(_ edge: CGFloat, _ wall: CGFloat, _ pivot: CGFloat) {
            let reach = edge - pivot
            guard reach != 0 else { return }
            let allowed = (wall - pivot) / reach
            if allowed >= 0 { scale = min(scale, allowed) }
        }
        if rect.minX < bounds.minX { limit(rect.minX, bounds.minX, pivot.x) }
        if rect.maxX > bounds.maxX { limit(rect.maxX, bounds.maxX, pivot.x) }
        if rect.minY < bounds.minY { limit(rect.minY, bounds.minY, pivot.y) }
        if rect.maxY > bounds.maxY { limit(rect.maxY, bounds.maxY, pivot.y) }
        return CGRect(
            x: pivot.x + (rect.minX - pivot.x) * scale, y: pivot.y + (rect.minY - pivot.y) * scale,
            width: rect.width * scale, height: rect.height * scale
        )
    }

    private static func clamp(_ point: CGPoint, to bounds: CGRect) -> CGPoint {
        CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX), y: min(max(point.y, bounds.minY), bounds.maxY))
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
