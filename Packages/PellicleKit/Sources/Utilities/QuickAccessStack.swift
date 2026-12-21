import CoreGraphics

/// The screen corner the Quick Access stack grows from.
public enum QuickAccessCorner: String, CaseIterable, Sendable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    public var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    public var isTop: Bool { self == .topLeft || self == .topRight }

    public var title: String {
        switch self {
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottomRight: "Bottom right"
        }
    }
}

public enum QuickAccessStack {
    /// Bottom-left origins, in the same coordinates as visible, for cards listed oldest first. The oldest sits in
    /// the corner and each newer card stacks away from it: upwards from a bottom corner, downwards from a top one.
    public static func origins(cardSizes: [CGSize], in visible: CGRect, corner: QuickAccessCorner, margin: CGFloat, spacing: CGFloat) -> [CGPoint] {
        var origins: [CGPoint] = []
        var edge = corner.isTop ? visible.maxY - margin : visible.minY + margin
        for size in cardSizes {
            let x = corner.isLeft ? visible.minX + margin : visible.maxX - margin - size.width
            if corner.isTop {
                origins.append(CGPoint(x: x, y: edge - size.height))
                edge -= size.height + spacing
            } else {
                origins.append(CGPoint(x: x, y: edge))
                edge += size.height + spacing
            }
        }
        return origins
    }

    /// Height the stack takes, spacing included after every card.
    public static func height(cardSizes: [CGSize], spacing: CGFloat) -> CGFloat {
        cardSizes.reduce(0) { $0 + $1.height + spacing }
    }

    /// The captures to bring back when several are restored at once, given newest first: the newest that fit,
    /// returned oldest first so the newest lands on top of the stack.
    public static func restoreOrder<T>(newestFirst items: [T], limit: Int) -> [T] {
        Array(items.prefix(max(limit, 0)).reversed())
    }
}

/// Which display the Quick Access stack opens on.
public enum QuickAccessDisplay: Equatable, Hashable, Sendable {
    /// The display under the pointer when the first card appears.
    case pointer
    /// The display that holds most of the captured area, or the pointer's when the capture has none.
    case capture
    /// The display with the menu bar.
    case main
    /// One display by its persistent identifier, or the pointer's while it isn't connected.
    case display(String)

    private static let displayPrefix = "display:"

    public init?(rawValue: String) {
        switch rawValue {
        case "pointer": self = .pointer
        case "capture": self = .capture
        case "main": self = .main
        default:
            guard rawValue.hasPrefix(Self.displayPrefix) else { return nil }
            let id = String(rawValue.dropFirst(Self.displayPrefix.count))
            guard !id.isEmpty else { return nil }
            self = .display(id)
        }
    }

    public var rawValue: String {
        switch self {
        case .pointer: "pointer"
        case .capture: "capture"
        case .main: "main"
        case .display(let id): Self.displayPrefix + id
        }
    }

    /// Index into displayIDs, which lists the connected displays with the main one first.
    public func resolve(displayIDs: [String], pointerIndex: Int, captureIndex: Int?) -> Int {
        guard !displayIDs.isEmpty else { return 0 }
        let pointer = displayIDs.indices.contains(pointerIndex) ? pointerIndex : 0
        switch self {
        case .pointer: return pointer
        case .capture: return captureIndex.flatMap { displayIDs.indices.contains($0) ? $0 : nil } ?? pointer
        case .main: return 0
        case .display(let id): return displayIDs.firstIndex(of: id) ?? pointer
        }
    }
}

public enum RetinaScaling {
    /// Pixel size of an image taken at scale once brought down to one pixel per point, or nil when it already is.
    public static func oneXPixelSize(width: Int, height: Int, scale: CGFloat) -> (width: Int, height: Int)? {
        guard scale > 1, width > 0, height > 0 else { return nil }
        let w = max(1, Int((CGFloat(width) / scale).rounded()))
        let h = max(1, Int((CGFloat(height) / scale).rounded()))
        return (w, h)
    }
}
