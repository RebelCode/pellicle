import CoreGraphics

/// Keeps the camera bubble inside the recorded area. Positions are stored as an anchor: how far along the
/// free space the bubble sits on each axis, 0...1, so a bubble in a corner stays there for any area or size.
public enum BubblePlacement {
    public static let inset: CGFloat = 16
    public static let snapDistance: CGFloat = 14
    /// Bottom-trailing corner in a y-up space.
    public static let defaultAnchor = CGPoint(x: 1, y: 0)

    /// The bubble's height for a preferred size, kept small enough that the area stays the subject.
    public static func fittedHeight(preferred: CGFloat, aspect: CGFloat, area: CGSize) -> CGFloat {
        let byHeight = area.height * 0.42
        let byWidth = area.width * 0.42 / max(aspect, 0.1)
        let inner = innerArea(area: CGRect(origin: .zero, size: area))
        let fits = max(0, min(inner.height, inner.width / max(aspect, 0.1)))
        return min(max(48, min(preferred, byHeight, byWidth)), fits).rounded()
    }

    public static func frame(size: CGSize, in area: CGRect, anchor: CGPoint?) -> CGRect {
        let anchor = anchor ?? defaultAnchor
        let free = freeSpace(for: size, in: area)
        let x = free.minX + free.width * min(max(anchor.x, 0), 1)
        let y = free.minY + free.height * min(max(anchor.y, 0), 1)
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    public static func anchor(for frame: CGRect, in area: CGRect) -> CGPoint {
        let free = freeSpace(for: frame.size, in: area)
        func fraction(_ value: CGFloat, _ start: CGFloat, _ length: CGFloat) -> CGFloat {
            length <= 0 ? 0.5 : min(max((value - start) / length, 0), 1)
        }
        return CGPoint(x: fraction(frame.minX, free.minX, free.width), y: fraction(frame.minY, free.minY, free.height))
    }

    /// Where a dragged bubble comes to rest: inside the area, pulled onto the inset edge when it's close.
    public static func settle(_ frame: CGRect, in area: CGRect) -> CGRect {
        let free = freeSpace(for: frame.size, in: area)
        func settle(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            guard high > low else { return (low + high) / 2 }
            let clamped = min(max(value, low), high)
            let nearest = [low, high, (low + high) / 2].min { abs($0 - clamped) < abs($1 - clamped) } ?? clamped
            return abs(nearest - clamped) <= snapDistance ? nearest : clamped
        }
        return CGRect(
            x: settle(frame.minX, free.minX, free.maxX).rounded(), y: settle(frame.minY, free.minY, free.maxY).rounded(),
            width: frame.width, height: frame.height
        )
    }

    /// Moves `rect` sideways off `obstacle`, to whichever side of it has room, staying inside `bounds`.
    /// With a frame, a rect with no room beside the obstacle stands clear above or below it instead, on the side
    /// nearer where it was, as long as that stays inside the frame. y runs up.
    public static func avoiding(_ rect: CGRect, obstacle: CGRect?, within bounds: CGRect, frame: CGRect? = nil, gap: CGFloat = 12) -> CGRect {
        guard let obstacle, rect.intersects(obstacle.insetBy(dx: -gap / 2, dy: -gap / 2)) else { return rect }
        let roomLeft = obstacle.minX - gap - bounds.minX
        let roomRight = bounds.maxX - obstacle.maxX - gap
        var moved = rect
        if roomLeft >= rect.width && (roomLeft >= roomRight || roomRight < rect.width) {
            moved.origin.x = min(rect.minX, obstacle.minX - gap - rect.width)
        } else if roomRight >= rect.width {
            moved.origin.x = max(rect.minX, obstacle.maxX + gap)
        } else if let frame {
            let above = obstacle.maxY + gap, below = obstacle.minY - gap - rect.height
            let fitsAbove = above + rect.height <= frame.maxY, fitsBelow = below >= frame.minY
            guard fitsAbove || fitsBelow else { return rect }
            let goesAbove = fitsAbove && (rect.midY >= obstacle.midY || !fitsBelow)
            moved.origin.y = (goesAbove ? above : below).rounded()
            return moved
        } else {
            return rect
        }
        moved.origin.x = moved.origin.x.rounded()
        return moved
    }

    /// Origins the bubble may take: the area inset on every side, less the bubble's own size.
    static func freeSpace(for size: CGSize, in area: CGRect) -> CGRect {
        let inner = innerArea(area: area)
        return CGRect(x: inner.minX, y: inner.minY, width: max(0, inner.width - size.width), height: max(0, inner.height - size.height))
    }

    private static func innerArea(area: CGRect) -> CGRect {
        area.insetBy(dx: min(inset, area.width / 4), dy: min(inset, area.height / 4))
    }
}
