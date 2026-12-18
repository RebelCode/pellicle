import CoreGraphics

/// Zoom and pan arithmetic for a canvas drawn centred in a view, then scaled and shifted by a pan offset.
public enum CanvasViewport {
    public static let zoomRange: ClosedRange<CGFloat> = 0.1...8
    public static let zoomSteps: [CGFloat] = [0.1, 0.25, 0.33, 0.5, 0.67, 0.75, 1, 1.25, 1.5, 2, 3, 4, 6, 8]

    /// The largest zoom that shows all of the content, never above actual size.
    public static func fitZoom(content: CGSize, available: CGSize) -> CGFloat {
        guard content.width > 0, content.height > 0, available.width > 0, available.height > 0 else { return 1 }
        return clamped(min(1, available.width / content.width, available.height / content.height))
    }

    public static func clamped(_ zoom: CGFloat) -> CGFloat {
        min(max(zoom, zoomRange.lowerBound), zoomRange.upperBound)
    }

    public static func zoomIn(from zoom: CGFloat) -> CGFloat {
        zoomSteps.first { $0 > zoom * 1.001 } ?? zoomRange.upperBound
    }

    public static func zoomOut(from zoom: CGFloat) -> CGFloat {
        zoomSteps.last { $0 < zoom / 1.001 } ?? zoomRange.lowerBound
    }

    public static func label(for zoom: CGFloat) -> String {
        "\(Int((zoom * 100).rounded()))%"
    }

    /// Top-left corner of the content in view coordinates.
    public static func origin(content: CGSize, zoom: CGFloat, view: CGRect, offset: CGPoint) -> CGPoint {
        CGPoint(x: view.midX - content.width * zoom / 2 + offset.x, y: view.midY - content.height * zoom / 2 + offset.y)
    }

    /// Centres the content on an axis where it fits, and otherwise lets it travel until its edge is margin inside the view.
    public static func clampedOffset(_ offset: CGPoint, content: CGSize, zoom: CGFloat, view: CGSize, margin: CGFloat) -> CGPoint {
        func axis(_ value: CGFloat, _ length: CGFloat, _ viewLength: CGFloat) -> CGFloat {
            let overflow = length * zoom - viewLength
            guard overflow > -margin * 2 else { return 0 }
            let slack = overflow / 2 + margin
            return min(max(value, -slack), slack)
        }
        return CGPoint(x: axis(offset.x, content.width, view.width), y: axis(offset.y, content.height, view.height))
    }

    /// The pan offset that keeps the content under anchor in place while the zoom changes.
    public static func offset(keeping anchor: CGPoint, from zoom: CGFloat, to newZoom: CGFloat, offset: CGPoint, content: CGSize, view: CGRect) -> CGPoint {
        let current = origin(content: content, zoom: zoom, view: view, offset: offset)
        let point = CGPoint(x: (anchor.x - current.x) / zoom, y: (anchor.y - current.y) / zoom)
        let centred = origin(content: content, zoom: newZoom, view: view, offset: .zero)
        return CGPoint(x: anchor.x - point.x * newZoom - centred.x, y: anchor.y - point.y * newZoom - centred.y)
    }
}
