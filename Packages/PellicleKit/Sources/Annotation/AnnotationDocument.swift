import CoreGraphics
import Foundation

public struct RGBAColor: Codable, Sendable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(hex: UInt32, alpha: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    public static let white = RGBAColor(red: 1, green: 1, blue: 1)
    public static let black = RGBAColor(red: 0, green: 0, blue: 0)

    public var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    public func withAlpha(_ alpha: Double) -> RGBAColor {
        RGBAColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    /// Relative luminance, used to pick white or black text on top of the colour.
    public var luminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }
}

public struct AnnotationItem: Codable, Sendable, Identifiable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case arrow, line, rectangle, ellipse, text, highlighter, pen, counter, pixelate, blur, spotlight

        /// Kinds whose geometry is the rectangle spanned by start and end.
        public var isBox: Bool {
            switch self {
            case .rectangle, .ellipse, .pixelate, .blur, .spotlight: true
            default: false
            }
        }

        public var isSegment: Bool { self == .arrow || self == .line }
        public var isFreehand: Bool { self == .pen || self == .highlighter }
    }

    public var id: UUID
    public var kind: Kind
    /// Points are in document space: points, top-left origin, y down.
    public var start: CGPoint
    public var end: CGPoint
    public var points: [CGPoint]
    public var color: RGBAColor
    public var lineWidth: CGFloat
    public var filled: Bool
    public var cornerRadius: CGFloat
    public var text: String
    public var fontSize: CGFloat
    public var textBackground: Bool

    public init(
        id: UUID = UUID(), kind: Kind, start: CGPoint = .zero, end: CGPoint = .zero, points: [CGPoint] = [],
        color: RGBAColor = RGBAColor(hex: 0xF2464B), lineWidth: CGFloat = 4, filled: Bool = false,
        cornerRadius: CGFloat = 0, text: String = "", fontSize: CGFloat = 24, textBackground: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.points = points
        self.color = color
        self.lineWidth = lineWidth
        self.filled = filled
        self.cornerRadius = cornerRadius
        self.text = text
        self.fontSize = fontSize
        self.textBackground = textBackground
    }

    public var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    public mutating func offset(by delta: CGVector) {
        start = CGPoint(x: start.x + delta.dx, y: start.y + delta.dy)
        end = CGPoint(x: end.x + delta.dx, y: end.y + delta.dy)
        points = points.map { CGPoint(x: $0.x + delta.dx, y: $0.y + delta.dy) }
    }
}

public struct AnnotationDocument: Codable, Sendable, Equatable {
    /// Where the base image lives on disk, when it came from a file. The pixels are passed to the renderer separately.
    public var baseImageURL: URL?
    /// Size of the base image in points.
    public var size: CGSize
    /// Pixels per point of the base image; the export keeps it.
    public var scale: CGFloat
    public var items: [AnnotationItem]
    /// Crop in document points; nil keeps the whole image.
    public var crop: CGRect?
    public var style: BeautifyStyle

    public init(size: CGSize, scale: CGFloat = 1, baseImageURL: URL? = nil, items: [AnnotationItem] = [], crop: CGRect? = nil, style: BeautifyStyle = BeautifyStyle()) {
        self.size = size
        self.scale = scale
        self.baseImageURL = baseImageURL
        self.items = items
        self.crop = crop
        self.style = style
    }

    public init(image: CGImage, scale: CGFloat, baseImageURL: URL? = nil) {
        self.init(size: CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale), scale: scale, baseImageURL: baseImageURL)
    }

    public var bounds: CGRect { CGRect(origin: .zero, size: size) }

    /// The visible part of the image: the crop clamped to the image, or the whole image.
    public var visibleRect: CGRect {
        guard let crop else { return bounds }
        let clamped = crop.standardized.intersection(bounds)
        return clamped.width >= 1 && clamped.height >= 1 ? clamped : bounds
    }

    /// Counter numbers follow creation order.
    public func counterNumber(of item: AnnotationItem) -> Int {
        var number = 0
        for candidate in items where candidate.kind == .counter {
            number += 1
            if candidate.id == item.id { return number }
        }
        return number + 1
    }

    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
