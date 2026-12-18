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
        case arrow, line, rectangle, ellipse, text, highlighter, pen, counter, pixelate, blur, spotlight, blackout

        /// Kinds whose geometry is the rectangle spanned by start and end.
        public var isBox: Bool {
            switch self {
            case .rectangle, .ellipse, .pixelate, .blur, .spotlight, .blackout: true
            default: false
            }
        }

        /// Box kinds drawn with rounded corners.
        public var hasCorners: Bool { isBox && self != .ellipse }
        /// Kinds whose outline can be dashed.
        public var hasDash: Bool { self == .arrow || self == .line || self == .rectangle || self == .ellipse }

        public var isSegment: Bool { self == .arrow || self == .line }
        public var isFreehand: Bool { self == .pen || self == .highlighter }
    }

    public enum ArrowStyle: String, Codable, Sendable, CaseIterable {
        /// A shaft that widens from a fine tail into swept-back barbs.
        case standard
        /// An even shaft with a solid head.
        case filled
        /// An even shaft with a head at each end.
        case double
        /// An even line that ends in a dot.
        case dot
    }

    public enum LineDash: String, Codable, Sendable, CaseIterable {
        case solid, dashed, dotted

        /// Dash lengths for a round-capped stroke of the given width; empty draws a solid line.
        public func pattern(lineWidth: CGFloat) -> [CGFloat] {
            switch self {
            case .solid: []
            case .dashed: [lineWidth * 1.6, lineWidth * 2.8]
            case .dotted: [0, lineWidth * 2.1]
            }
        }
    }

    public enum TextStyle: String, Codable, Sendable, CaseIterable {
        case plain, outlined, pill, shadowed
    }

    public enum TextWeight: String, Codable, Sendable, CaseIterable {
        case regular, medium, bold, heavy

        /// Core Text weight trait, the same scale as NSFont.Weight.
        public var trait: CGFloat {
            switch self {
            case .regular: 0
            case .medium: 0.23
            case .bold: 0.4
            case .heavy: 0.56
            }
        }
    }

    public enum TextAlignment: String, Codable, Sendable, CaseIterable {
        case left, center, right
    }

    public enum CounterStyle: String, Codable, Sendable, CaseIterable {
        case filled, outlined
    }

    public enum CounterFormat: String, Codable, Sendable, CaseIterable {
        case numbers, letters

        /// 1, 2, 3 or A, B … Z, AA, AB.
        public func label(for value: Int) -> String {
            switch self {
            case .numbers:
                return String(value)
            case .letters:
                guard value > 0 else { return String(value) }
                var remaining = value
                var letters = ""
                while remaining > 0 {
                    remaining -= 1
                    letters = String(UnicodeScalar(UInt8(65 + remaining % 26))) + letters
                    remaining /= 26
                }
                return letters
            }
        }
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
    public var arrowStyle: ArrowStyle
    /// Control point of a curved arrow's quadratic curve; nil keeps the arrow straight.
    public var control: CGPoint?
    public var dash: LineDash
    public var textStyle: TextStyle
    public var fontWeight: TextWeight
    public var textAlignment: TextAlignment
    public var counterStyle: CounterStyle
    public var counterFormat: CounterFormat

    public init(
        id: UUID = UUID(), kind: Kind, start: CGPoint = .zero, end: CGPoint = .zero, points: [CGPoint] = [],
        color: RGBAColor = RGBAColor(hex: 0xF2464B), lineWidth: CGFloat = 4, filled: Bool = false,
        cornerRadius: CGFloat = 0, text: String = "", fontSize: CGFloat = 24,
        arrowStyle: ArrowStyle = .standard, control: CGPoint? = nil, dash: LineDash = .solid,
        textStyle: TextStyle = .shadowed, fontWeight: TextWeight = .bold, textAlignment: TextAlignment = .left,
        counterStyle: CounterStyle = .filled, counterFormat: CounterFormat = .numbers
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
        self.arrowStyle = arrowStyle
        self.control = control
        self.dash = dash
        self.textStyle = textStyle
        self.fontWeight = fontWeight
        self.textAlignment = textAlignment
        self.counterStyle = counterStyle
        self.counterFormat = counterFormat
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, start, end, points, color, lineWidth, filled, cornerRadius, text, fontSize
        case arrowStyle, control, dash, textStyle, fontWeight, textAlignment, counterStyle, counterFormat
    }

    private enum LegacyKeys: String, CodingKey {
        case textBackground
    }

    /// Saved documents outlive the build that wrote them: fields added later, or missing, fall back to their defaults,
    /// and the old text background flag becomes the pill style. Only the kind is required.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AnnotationItem(kind: try container.decode(Kind.self, forKey: .kind))
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? defaults.id
        kind = defaults.kind
        start = try container.decodeIfPresent(CGPoint.self, forKey: .start) ?? defaults.start
        end = try container.decodeIfPresent(CGPoint.self, forKey: .end) ?? defaults.end
        points = try container.decodeIfPresent([CGPoint].self, forKey: .points) ?? defaults.points
        color = try container.decodeIfPresent(RGBAColor.self, forKey: .color) ?? defaults.color
        lineWidth = try container.decodeIfPresent(CGFloat.self, forKey: .lineWidth) ?? defaults.lineWidth
        filled = try container.decodeIfPresent(Bool.self, forKey: .filled) ?? defaults.filled
        cornerRadius = try container.decodeIfPresent(CGFloat.self, forKey: .cornerRadius) ?? defaults.cornerRadius
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? defaults.text
        fontSize = try container.decodeIfPresent(CGFloat.self, forKey: .fontSize) ?? defaults.fontSize
        arrowStyle = try container.decodeIfPresent(ArrowStyle.self, forKey: .arrowStyle) ?? .standard
        control = try container.decodeIfPresent(CGPoint.self, forKey: .control)
        dash = try container.decodeIfPresent(LineDash.self, forKey: .dash) ?? .solid
        if let style = try container.decodeIfPresent(TextStyle.self, forKey: .textStyle) {
            textStyle = style
        } else {
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            textStyle = try legacy.decodeIfPresent(Bool.self, forKey: .textBackground) == true ? .pill : .shadowed
        }
        fontWeight = try container.decodeIfPresent(TextWeight.self, forKey: .fontWeight) ?? .bold
        textAlignment = try container.decodeIfPresent(TextAlignment.self, forKey: .textAlignment) ?? .left
        counterStyle = try container.decodeIfPresent(CounterStyle.self, forKey: .counterStyle) ?? .filled
        counterFormat = try container.decodeIfPresent(CounterFormat.self, forKey: .counterFormat) ?? .numbers
    }

    public var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    public mutating func offset(by delta: CGVector) {
        start = CGPoint(x: start.x + delta.dx, y: start.y + delta.dy)
        end = CGPoint(x: end.x + delta.dx, y: end.y + delta.dy)
        points = points.map { CGPoint(x: $0.x + delta.dx, y: $0.y + delta.dy) }
        control = control.map { CGPoint(x: $0.x + delta.dx, y: $0.y + delta.dy) }
    }
}

public struct BeautifyStyle: Codable, Sendable, Equatable {
    public enum Background: Codable, Sendable, Equatable {
        case none
        case solid(RGBAColor)
        case gradient(RGBAColor, RGBAColor)
    }

    public enum Aspect: String, Codable, Sendable, CaseIterable {
        case auto, wide, standard, square

        public var ratio: CGFloat? {
            switch self {
            case .auto: nil
            case .wide: 16.0 / 9.0
            case .standard: 4.0 / 3.0
            case .square: 1
            }
        }

        public var title: String {
            switch self {
            case .auto: "Auto"
            case .wide: "16:9"
            case .standard: "4:3"
            case .square: "1:1"
            }
        }
    }

    public var enabled: Bool
    public var padding: CGFloat
    public var background: Background
    public var cornerRadius: CGFloat
    public var shadow: Bool
    public var aspect: Aspect

    public init(
        enabled: Bool = false, padding: CGFloat = 64, background: Background = BeautifyStyle.gradients[0],
        cornerRadius: CGFloat = 12, shadow: Bool = true, aspect: Aspect = .auto
    ) {
        self.enabled = enabled
        self.padding = padding
        self.background = background
        self.cornerRadius = cornerRadius
        self.shadow = shadow
        self.aspect = aspect
    }

    public static let gradients: [Background] = [
        .gradient(RGBAColor(hex: 0x5B8DEF), RGBAColor(hex: 0xA77BF3)),
        .gradient(RGBAColor(hex: 0xFF9A6B), RGBAColor(hex: 0xF25F8C)),
        .gradient(RGBAColor(hex: 0x3CC9A6), RGBAColor(hex: 0x2B7FD9)),
        .gradient(RGBAColor(hex: 0xFFD36B), RGBAColor(hex: 0xFF7E5F)),
        .gradient(RGBAColor(hex: 0x2E3A59), RGBAColor(hex: 0x111827)),
        .gradient(RGBAColor(hex: 0xE8ECF3), RGBAColor(hex: 0xC9D3E3)),
    ]

    public static let solids: [Background] = [
        .solid(RGBAColor(hex: 0xFFFFFF)),
        .solid(RGBAColor(hex: 0xF1EEE8)),
        .solid(RGBAColor(hex: 0x1F2329)),
        .solid(RGBAColor(hex: 0x4F6BED)),
        .solid(RGBAColor(hex: 0x37B37E)),
        .solid(RGBAColor(hex: 0xF0A04B)),
    ]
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
    /// The value the first counter of each format shows; later ones count on from it.
    public var counterStart: Int

    public init(
        size: CGSize, scale: CGFloat = 1, baseImageURL: URL? = nil, items: [AnnotationItem] = [], crop: CGRect? = nil,
        style: BeautifyStyle = BeautifyStyle(), counterStart: Int = 1
    ) {
        self.size = size
        self.scale = scale
        self.baseImageURL = baseImageURL
        self.items = items
        self.crop = crop
        self.style = style
        self.counterStart = counterStart
    }

    private enum CodingKeys: String, CodingKey {
        case baseImageURL, size, scale, items, crop, style, counterStart
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        baseImageURL = try? container.decodeIfPresent(URL.self, forKey: .baseImageURL)
        size = try container.decode(CGSize.self, forKey: .size)
        scale = try container.decodeIfPresent(CGFloat.self, forKey: .scale) ?? 1
        // Items of a kind this build doesn't know are dropped instead of failing the whole document.
        items = try container.decodeIfPresent([LossyItem].self, forKey: .items)?.compactMap(\.item) ?? []
        crop = try container.decodeIfPresent(CGRect.self, forKey: .crop)
        style = try container.decodeIfPresent(BeautifyStyle.self, forKey: .style) ?? BeautifyStyle()
        counterStart = try container.decodeIfPresent(Int.self, forKey: .counterStart) ?? 1
    }

    private struct LossyItem: Decodable {
        let item: AnnotationItem?

        init(from decoder: Decoder) throws {
            item = try? AnnotationItem(from: decoder)
        }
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

    /// Counters count on in stacking order from counterStart, numbers and letters each in their own sequence.
    public func counterNumber(of item: AnnotationItem) -> Int {
        var number = counterStart - 1
        for candidate in items where candidate.kind == .counter && candidate.counterFormat == item.counterFormat {
            number += 1
            if candidate.id == item.id { return number }
        }
        return number + 1
    }

    public func counterLabel(of item: AnnotationItem) -> String {
        item.counterFormat.label(for: counterNumber(of: item))
    }

    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// True when nothing sits on top of the image: no items, no crop and no background.
    public var isPlain: Bool { items.isEmpty && crop == nil && !style.enabled }

    /// True when the document describes an image of this many pixels, so it can be laid back on top of it.
    public func fits(pixelWidth: Int, pixelHeight: Int) -> Bool {
        guard scale.isFinite, scale > 0, scale <= 8, size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return false
        }
        return abs(size.width * scale - CGFloat(pixelWidth)) < 1.5 && abs(size.height * scale - CGFloat(pixelHeight)) < 1.5
    }
}

// A style saved by an older build keeps its fields; ones added later fall back to their defaults.

extension BeautifyStyle {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = BeautifyStyle()
        self.init(
            enabled: try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled,
            padding: try container.decodeIfPresent(CGFloat.self, forKey: .padding) ?? defaults.padding,
            background: (try? container.decodeIfPresent(Background.self, forKey: .background)) ?? defaults.background,
            cornerRadius: try container.decodeIfPresent(CGFloat.self, forKey: .cornerRadius) ?? defaults.cornerRadius,
            shadow: try container.decodeIfPresent(Bool.self, forKey: .shadow) ?? defaults.shadow,
            aspect: (try? container.decodeIfPresent(Aspect.self, forKey: .aspect)) ?? defaults.aspect
        )
    }
}
