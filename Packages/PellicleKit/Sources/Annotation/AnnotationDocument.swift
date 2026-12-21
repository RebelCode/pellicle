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
        /// A picture laid on the canvas, drawn from imageURL.
        case image

        /// Kinds whose geometry is the rectangle spanned by start and end.
        public var isBox: Bool {
            switch self {
            case .rectangle, .ellipse, .pixelate, .blur, .spotlight, .blackout, .image: true
            default: false
            }
        }

        /// Box kinds drawn with rounded corners.
        public var hasCorners: Bool { isBox && self != .ellipse && self != .image }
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
        /// A translucent marker band behind dark text.
        case marker
        /// Coloured text in a light box with a coloured rim.
        case boxed
        /// Coloured text on a dark, translucent caption plate.
        case caption

        /// Styles that sit the text on a plate of their own.
        public var hasPlate: Bool { self == .pill || self == .marker || self == .boxed || self == .caption }
    }

    /// How pixelate and blur hide what's under them.
    public enum FilterMode: String, Codable, Sendable, CaseIterable {
        /// The plain filter, the look older documents were drawn with.
        case smooth
        /// The area becomes a pattern drawn from the item's random seed and the area's one mean colour, so nothing of
        /// what was there is left in the exported image.
        case secure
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
    public var filterMode: FilterMode
    /// A highlighter band fitted to a line of text; nil sizes the band from the line width.
    public var bandHeight: CGFloat?
    /// The random seed a secure pixelate or blur draws its pattern from, made when the item is.
    public var noiseSeed: UInt32?
    /// The picture an image layer shows, stretched over the rect spanned by start and end.
    public var imageURL: URL?
    /// How an image layer's picture is turned from its pixels as stored.
    public var imageOrientation: ImageOrientation

    public init(
        id: UUID = UUID(), kind: Kind, start: CGPoint = .zero, end: CGPoint = .zero, points: [CGPoint] = [],
        color: RGBAColor = RGBAColor(hex: 0xF2464B), lineWidth: CGFloat = 4, filled: Bool = false,
        cornerRadius: CGFloat = 0, text: String = "", fontSize: CGFloat = 24,
        arrowStyle: ArrowStyle = .standard, control: CGPoint? = nil, dash: LineDash = .solid,
        textStyle: TextStyle = .shadowed, fontWeight: TextWeight = .bold, textAlignment: TextAlignment = .left,
        counterStyle: CounterStyle = .filled, counterFormat: CounterFormat = .numbers,
        filterMode: FilterMode = .smooth, bandHeight: CGFloat? = nil, noiseSeed: UInt32? = nil,
        imageURL: URL? = nil, imageOrientation: ImageOrientation = .up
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
        self.filterMode = filterMode
        self.bandHeight = bandHeight
        self.noiseSeed = noiseSeed
        self.imageURL = imageURL
        self.imageOrientation = imageOrientation
    }

    /// A fresh seed for a secure filter, from the system's random source.
    public static func makeNoiseSeed() -> UInt32 {
        var generator = SystemRandomNumberGenerator()
        return UInt32.random(in: .min ... .max, using: &generator)
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, start, end, points, color, lineWidth, filled, cornerRadius, text, fontSize
        case arrowStyle, control, dash, textStyle, fontWeight, textAlignment, counterStyle, counterFormat
        case filterMode, bandHeight, noiseSeed, imageURL, imageOrientation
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
        // A style or mode this build doesn't know falls back instead of dropping the item.
        filterMode = (try? container.decodeIfPresent(FilterMode.self, forKey: .filterMode)) ?? .smooth
        bandHeight = try container.decodeIfPresent(CGFloat.self, forKey: .bandHeight)
        noiseSeed = try? container.decodeIfPresent(UInt32.self, forKey: .noiseSeed)
        imageURL = try? container.decodeIfPresent(URL.self, forKey: .imageURL)
        imageOrientation = try container.decodeIfPresent(ImageOrientation.self, forKey: .imageOrientation) ?? .up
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

public struct AnnotationDocument: Codable, Sendable, Equatable {
    /// Where the base image lives on disk, when it came from a file. The pixels are passed to the renderer separately.
    public var baseImageURL: URL?
    /// Size of the base image in points, as its pixels are stored, before orientation turns it.
    public var size: CGSize
    /// Pixels per point of the base image; the export keeps it.
    public var scale: CGFloat
    public var items: [AnnotationItem]
    /// Crop in document points; nil keeps the whole image.
    public var crop: CGRect?
    public var style: BeautifyStyle
    /// The value the first counter of each format shows; later ones count on from it.
    public var counterStart: Int
    /// The exported image is scaled by this much across and down; one by one keeps its pixels as they are.
    public var outputScale: CGSize
    /// How the base image is turned. Items, crop and canvas are all in the turned image's space.
    public var orientation: ImageOrientation
    /// Room added around the image.
    public var canvasPadding: CanvasPadding
    /// What fills the added room; nil leaves it transparent.
    public var canvasFill: RGBAColor?

    public init(
        size: CGSize, scale: CGFloat = 1, baseImageURL: URL? = nil, items: [AnnotationItem] = [], crop: CGRect? = nil,
        style: BeautifyStyle = BeautifyStyle(), counterStart: Int = 1, outputScale: CGSize = CGSize(width: 1, height: 1),
        orientation: ImageOrientation = .up, canvasPadding: CanvasPadding = .zero, canvasFill: RGBAColor? = nil
    ) {
        self.size = size
        self.scale = scale
        self.baseImageURL = baseImageURL
        self.items = items
        self.crop = crop
        self.style = style
        self.counterStart = counterStart
        self.outputScale = outputScale
        self.orientation = orientation
        self.canvasPadding = canvasPadding
        self.canvasFill = canvasFill
    }

    private enum CodingKeys: String, CodingKey {
        case baseImageURL, size, scale, items, crop, style, counterStart, outputScale, orientation, canvasPadding, canvasFill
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
        outputScale = try container.decodeIfPresent(CGSize.self, forKey: .outputScale) ?? CGSize(width: 1, height: 1)
        orientation = try container.decodeIfPresent(ImageOrientation.self, forKey: .orientation) ?? .up
        canvasPadding = try container.decodeIfPresent(CanvasPadding.self, forKey: .canvasPadding) ?? .zero
        canvasFill = try container.decodeIfPresent(RGBAColor.self, forKey: .canvasFill)
    }

    /// True when the export keeps the rendered pixels as they are.
    public var isNativeSize: Bool { outputScale.width == 1 && outputScale.height == 1 }

    /// Pixels per point the exported image carries: a downsized Retina image comes down towards 1x first, so it keeps
    /// its size on screen, and an enlarged one keeps the density it had.
    public var exportScale: CGFloat {
        let factor = min(outputScale.width, outputScale.height)
        return min(max(scale * factor, 1), max(scale, 1))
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

    /// The image as it shows, turned, in document space.
    public var bounds: CGRect { CGRect(origin: .zero, size: orientation.size(for: size)) }

    /// The image with the added room around it; reaches into negative coordinates on the top and left.
    public var canvasRect: CGRect {
        let padding = canvasPadding
        let image = bounds
        return CGRect(
            x: -padding.left, y: -padding.top,
            width: image.width + padding.left + padding.right, height: image.height + padding.top + padding.bottom
        )
    }

    /// The visible part of the canvas: the crop clamped to the canvas, or the whole canvas.
    public var visibleRect: CGRect {
        let canvas = canvasRect
        guard let crop else { return canvas }
        let clamped = crop.standardized.intersection(canvas)
        return clamped.width >= 1 && clamped.height >= 1 ? clamped : canvas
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

    /// True when the image shows as taken: no items, no crop, no background, not turned, no added canvas and not resized.
    public var isPlain: Bool {
        items.isEmpty && crop == nil && !style.enabled && orientation == .up && canvasPadding.isZero && isNativeSize
    }

    /// True when the document describes an image of this many pixels, so it can be laid back on top of it.
    public func fits(pixelWidth: Int, pixelHeight: Int) -> Bool {
        guard scale.isFinite, scale > 0, scale <= 8, size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return false
        }
        return abs(size.width * scale - CGFloat(pixelWidth)) < 1.5 && abs(size.height * scale - CGFloat(pixelHeight)) < 1.5
    }

    public static let maxItems = 5000
    /// Points in one pen or highlighter stroke.
    public static let maxPoints = 20_000

    /// Every value a damaged or crafted file could push out of range, brought back inside what the editor makes, so
    /// nothing drawn from the document overflows or allocates without bound. NaN and infinities take the defaults.
    public func sanitized() -> AnnotationDocument {
        var document = self
        let reach = max(abs(size.width), abs(size.height)).clamped(to: 0...1_000_000, orElse: 0) * 4 + 10_000
        func point(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x.clamped(to: -reach...reach, orElse: 0), y: point.y.clamped(to: -reach...reach, orElse: 0))
        }
        document.items = items.prefix(Self.maxItems).map { item in
            let defaults = AnnotationItem(kind: item.kind)
            var item = item
            item.start = point(item.start)
            item.end = point(item.end)
            item.control = item.control.map(point)
            item.points = item.points.prefix(Self.maxPoints).map(point)
            item.lineWidth = item.lineWidth.clamped(to: 0...256, orElse: defaults.lineWidth)
            item.cornerRadius = item.cornerRadius.clamped(to: 0...1000, orElse: defaults.cornerRadius)
            item.fontSize = item.fontSize.clamped(to: 1...1000, orElse: defaults.fontSize)
            item.bandHeight = item.bandHeight.map { $0.clamped(to: 1...1000, orElse: 12) }
            return item
        }.filter { $0.kind != .image || $0.imageURL != nil }
        if let crop, ![crop.minX, crop.minY, crop.width, crop.height].allSatisfy(\.isFinite) { document.crop = nil }
        document.style = style.sanitized()
        document.counterStart = min(max(counterStart, 1), 999)
        document.outputScale = CGSize(
            width: outputScale.width.clamped(to: ImageResize.scaleRange, orElse: 1),
            height: outputScale.height.clamped(to: ImageResize.scaleRange, orElse: 1)
        )
        document.canvasPadding = canvasPadding.sanitized()
        return document
    }

    /// An image layer shows only a picture from inside directory; a layer pointing anywhere else is dropped.
    public func keepingLayerImages(inside directory: URL) -> AnnotationDocument {
        var document = self
        document.items.removeAll { item in
            item.kind == .image && !(item.imageURL.map { BeautifyBackdrop.isPicture($0, inside: directory) } ?? false)
        }
        return document
    }

    /// Items from the pasteboard, checked the way a loaded document is: values clamped and any image layer that
    /// points outside directory dropped, so a crafted pasteboard can't make the editor read a file elsewhere.
    public func pastable(_ items: [AnnotationItem], layersInside directory: URL) -> [AnnotationItem] {
        var document = self
        document.items = items
        return document.sanitized().keepingLayerImages(inside: directory).items
    }

    /// The pictures the image layers show, each once, in stacking order.
    public var layerImageURLs: [URL] {
        var seen = Set<URL>()
        return items.compactMap { $0.kind == .image ? $0.imageURL : nil }.filter { seen.insert($0).inserted }
    }

    /// A background picture loads only from inside directory; one from anywhere else, or off the web, gives way
    /// to the default background.
    public func keepingBackgroundPictures(inside directory: URL) -> AnnotationDocument {
        guard case .image(let url) = style.background, !BeautifyBackdrop.isPicture(url, inside: directory) else { return self }
        var document = self
        document.style.background = BeautifyStyle().background
        return document
    }
}

extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>, orElse fallback: CGFloat) -> CGFloat {
        isFinite ? Swift.min(Swift.max(self, range.lowerBound), range.upperBound) : fallback
    }
}

