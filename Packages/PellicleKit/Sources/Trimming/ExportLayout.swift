import CoreGraphics

/// The shape an export is framed to. Landscape, square and vertical either fit the whole recording on a background,
/// which is the backdrop's own aspect ratio, or crop it to fill the frame around a focus point.
public enum ExportLayout: String, CaseIterable, Codable, Sendable {
    case original, landscape, square, vertical

    /// Width over height; nil keeps the recording's own.
    public var ratio: CGFloat? {
        switch self {
        case .original: nil
        case .landscape: 16.0 / 9.0
        case .square: 1
        case .vertical: 9.0 / 16.0
        }
    }

    public var title: String {
        switch self {
        case .original: "Original"
        case .landscape: "Landscape 16:9"
        case .square: "Square 1:1"
        case .vertical: "Vertical 9:16"
        }
    }

    /// The layout a picture of this ratio reads as, within a hair; original for anything else.
    public static func matching(ratio: CGFloat?) -> ExportLayout {
        guard let ratio else { return .original }
        return allCases.first { $0.ratio.map { abs($0 - ratio) < 0.001 } ?? false } ?? .original
    }
}

/// Cropping a picture to another shape: the biggest rect of that ratio that fits, centred on a focus point but never past an edge.
public enum FillCrop {
    /// The crop in pixels from the top-left corner. focus is a fraction of the picture from its top-left corner.
    public static func rect(content: CGSize, ratio: CGFloat, focus: CGPoint) -> CGRect {
        guard content.width > 0, content.height > 0, ratio > 0, ratio.isFinite else { return CGRect(origin: .zero, size: content) }
        var width = content.width, height = content.height
        if width / height > ratio {
            width = (height * ratio).rounded()
        } else {
            height = (width / ratio).rounded()
        }
        let fx = focus.x.isFinite ? focus.x : 0.5, fy = focus.y.isFinite ? focus.y : 0.5
        let x = min(max(fx * content.width - width / 2, 0), content.width - width)
        let y = min(max(fy * content.height - height / 2, 0), content.height - height)
        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }

    /// The size a filled export renders at: the target ratio with the recording's shorter side, even on both sides for the encoders.
    public static func outputSize(content: CGSize, ratio: CGFloat) -> CGSize {
        guard content.width > 0, content.height > 0, ratio > 0, ratio.isFinite else { return content }
        let short = min(content.width, content.height)
        let size = ratio >= 1 ? CGSize(width: short * ratio, height: short) : CGSize(width: short, height: short / ratio)
        func even(_ value: CGFloat) -> CGFloat { max(2, (value / 2).rounded() * 2) }
        return CGSize(width: even(size.width), height: even(size.height))
    }

    /// The focus after dragging the picture by offset points on a preview of previewSize: the picture follows the hand,
    /// so the focus moves the other way. The result is kept where the crop still fits.
    public static func focus(_ focus: CGPoint, draggedBy offset: CGSize, preview previewSize: CGSize, content: CGSize, ratio: CGFloat) -> CGPoint {
        let crop = rect(content: content, ratio: ratio, focus: focus)
        guard previewSize.width > 0, previewSize.height > 0, content.width > 0, content.height > 0 else { return focus }
        let pixelsPerPoint = crop.width / previewSize.width
        let center = CGPoint(x: crop.midX - offset.width * pixelsPerPoint, y: crop.midY - offset.height * pixelsPerPoint)
        let halfX = crop.width / 2 / content.width, halfY = crop.height / 2 / content.height
        return CGPoint(x: min(max(center.x / content.width, halfX), 1 - halfX), y: min(max(center.y / content.height, halfY), 1 - halfY))
    }
}
