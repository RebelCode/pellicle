import CoreGraphics
import CoreImage
import CoreText
import Foundation

public enum AnnotationRenderer {
    public struct Layout: Sendable, Equatable {
        /// Output size in points.
        public var canvasSize: CGSize
        /// Where the visible part of the image lands in the output, in points.
        public var imageRect: CGRect
        /// The rounded frame around the image: the image plus its inset band.
        public var frameRect: CGRect
    }

    private static let shadowColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.28)
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    // MARK: Public entry points

    /// Annotations, crop and beautify, at the document's pixel scale.
    public static func render(_ document: AnnotationDocument, baseImage: CGImage) -> CGImage? {
        guard let annotated = renderAnnotated(document, baseImage: baseImage) else { return nil }
        let visible = document.visibleRect
        let cropped: CGImage
        if visible == document.bounds {
            cropped = annotated
        } else {
            guard let image = annotated.cropping(to: pixelRect(visible, scale: pixelScale(document, baseImage))) else { return nil }
            cropped = image
        }
        guard document.style.enabled else { return cropped }
        return beautify(cropped, document: document, colorSpace: colorSpace(for: baseImage))
    }

    /// The base image with every item drawn on top, uncropped and without beautify.
    public static func renderAnnotated(_ document: AnnotationDocument, baseImage: CGImage) -> CGImage? {
        let width = baseImage.width
        let height = baseImage.height
        guard let context = makeContext(width: width, height: height, colorSpace: colorSpace(for: baseImage)) else { return nil }
        let scale = pixelScale(document, baseImage)
        context.interpolationQuality = .high
        context.draw(baseImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)

        var spotlightDrawn = false
        for item in document.items {
            switch item.kind {
            case .arrow: drawArrow(item, in: context, scale: scale)
            case .line: drawLine(item, in: context, scale: scale)
            case .rectangle: drawRectangle(item, in: context, scale: scale)
            case .ellipse: drawEllipse(item, in: context, scale: scale)
            case .text: drawText(item, in: context, scale: scale)
            case .highlighter: drawHighlighter(item, in: context)
            case .pen: drawPen(item, in: context)
            case .counter: drawCounter(item, number: document.counterNumber(of: item), in: context, scale: scale)
            case .pixelate, .blur: drawFilter(item, in: context, scale: scale, imageHeight: height)
            case .spotlight:
                guard !spotlightDrawn else { continue }
                spotlightDrawn = true
                drawSpotlights(document.items.filter { $0.kind == .spotlight }, bounds: document.bounds, in: context)
            }
        }
        return context.makeImage()
    }

    public static func layout(for document: AnnotationDocument) -> Layout {
        let visible = document.visibleRect.size
        let style = document.style
        guard style.enabled else {
            let rect = CGRect(origin: .zero, size: visible)
            return Layout(canvasSize: visible, imageRect: rect, frameRect: rect)
        }
        let inset = max(0, style.inset)
        let margin = max(0, style.padding) + max(0, style.border)
        let frame = CGSize(width: visible.width + inset * 2, height: visible.height + inset * 2)
        var width = frame.width + margin * 2
        var height = frame.height + margin * 2
        if let ratio = style.ratio {
            if width / height < ratio {
                width = height * ratio
            } else {
                height = width / ratio
            }
        }
        let scale = max(document.scale, 1)
        width = (width * scale).rounded(.up) / scale
        height = (height * scale).rounded(.up) / scale
        func place(free: CGFloat, side: Int) -> CGFloat {
            let offset = side < 0 ? 0 : side > 0 ? free : free / 2
            return (offset * scale).rounded() / scale
        }
        let frameRect = CGRect(
            origin: CGPoint(x: place(free: width - frame.width, side: style.alignment.horizontal), y: place(free: height - frame.height, side: style.alignment.vertical)),
            size: frame
        )
        return Layout(canvasSize: CGSize(width: width, height: height), imageRect: frameRect.insetBy(dx: inset, dy: inset), frameRect: frameRect)
    }

    /// The area an item covers, for selection and hit testing.
    public static func bounds(of item: AnnotationItem) -> CGRect {
        switch item.kind {
        case .arrow:
            let head = arrowHead(for: item)
            return item.rect.insetBy(dx: -head.halfWidth - item.lineWidth, dy: -head.halfWidth - item.lineWidth)
        case .line:
            return item.rect.insetBy(dx: -item.lineWidth, dy: -item.lineWidth)
        case .rectangle, .ellipse, .pixelate, .blur, .spotlight:
            return item.rect
        case .pen, .highlighter:
            let width = item.kind == .highlighter ? highlighterWidth(item) : item.lineWidth
            return pointsBounds(item.points).insetBy(dx: -width / 2, dy: -width / 2)
        case .text:
            return textBounds(of: item)
        case .counter:
            let radius = counterRadius(of: item)
            return CGRect(x: item.start.x - radius, y: item.start.y - radius, width: radius * 2, height: radius * 2)
        }
    }

    public static func counterRadius(of item: AnnotationItem) -> CGFloat {
        10 + item.lineWidth * 2
    }

    public static func highlighterWidth(_ item: AnnotationItem) -> CGFloat {
        max(12, item.lineWidth * 4.5)
    }

    public static func textFont(size: CGFloat) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        return CTFontCreateCopyWithSymbolicTraits(base, size, nil, .traitBold, .traitBold) ?? base
    }

    /// Padding between the text and the edge of its box, also used without a background so the box doesn't jump.
    public static func textInsets(fontSize: CGFloat) -> CGSize {
        CGSize(width: (fontSize * 0.45).rounded(), height: (fontSize * 0.22).rounded())
    }

    public static func textBounds(of item: AnnotationItem) -> CGRect {
        let insets = textInsets(fontSize: item.fontSize)
        let size = textSize(item.text.isEmpty ? " " : item.text, fontSize: item.fontSize)
        return CGRect(x: item.start.x, y: item.start.y, width: size.width + insets.width * 2, height: size.height + insets.height * 2)
    }

    public static func textSize(_ text: String, fontSize: CGFloat) -> CGSize {
        let framesetter = CTFramesetterCreateWithAttributedString(attributedText(text, fontSize: fontSize, color: .black))
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: 0), nil,
            CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude), nil
        )
        return CGSize(width: ceil(size.width), height: ceil(max(size.height, fontSize * 1.2)))
    }

    /// Colour used for text drawn on a background pill of the given colour.
    public static func contrastingColor(for color: RGBAColor) -> RGBAColor {
        color.luminance > 0.62 ? RGBAColor(hex: 0x111111) : .white
    }

    // MARK: Items

    private static func drawArrow(_ item: AnnotationItem, in context: CGContext, scale: CGFloat) {
        guard let path = arrowPath(item) else { return }
        context.saveGState()
        applyShadow(context, scale: scale)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(item.color.cgColor)
        context.setStrokeColor(item.color.cgColor)
        context.setLineJoin(.round)
        context.setLineWidth(max(1, item.lineWidth * 0.55))
        context.addPath(path)
        context.drawPath(using: .fillStroke)
        context.endTransparencyLayer()
        context.restoreGState()
    }

    struct ArrowHead {
        var length: CGFloat
        var halfWidth: CGFloat
    }

    static func arrowHead(for item: AnnotationItem) -> ArrowHead {
        let length = hypot(item.end.x - item.start.x, item.end.y - item.start.y)
        let headLength = min(item.lineWidth * 3.4 + 10, length * 0.7)
        return ArrowHead(length: headLength, halfWidth: headLength * 0.6)
    }

    /// A filled arrow: a shaft that widens from a fine tail to the head, with swept-back barbs.
    /// The outline is stroked with a round join, which rounds every corner.
    public static func arrowPath(_ item: AnnotationItem) -> CGPath? {
        let dx = item.end.x - item.start.x
        let dy = item.end.y - item.start.y
        let length = hypot(dx, dy)
        guard length >= 1 else { return nil }
        let head = arrowHead(for: item)
        let width = item.lineWidth
        let tail = width * 0.2
        let neck = max(width * 0.6, 1)
        let neckX = length - head.length * 0.78
        let wingX = length - head.length

        let path = CGMutablePath()
        let transform = CGAffineTransform(translationX: item.start.x, y: item.start.y).rotated(by: atan2(dy, dx))
        path.addLines(between: [
            CGPoint(x: 0, y: -tail),
            CGPoint(x: neckX, y: -neck),
            CGPoint(x: wingX, y: -head.halfWidth),
            CGPoint(x: length, y: 0),
            CGPoint(x: wingX, y: head.halfWidth),
            CGPoint(x: neckX, y: neck),
            CGPoint(x: 0, y: tail),
        ], transform: transform)
        path.closeSubpath()
        return path
    }

    private static func drawLine(_ item: AnnotationItem, in context: CGContext, scale: CGFloat) {
        context.saveGState()
        applyShadow(context, scale: scale)
        context.setStrokeColor(item.color.cgColor)
        context.setLineWidth(item.lineWidth)
        context.setLineCap(.round)
        context.move(to: item.start)
        context.addLine(to: item.end)
        context.strokePath()
        context.restoreGState()
    }

    private static func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let radius = min(max(radius, 0), rect.width / 2, rect.height / 2)
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    private static func drawRectangle(_ item: AnnotationItem, in context: CGContext, scale: CGFloat) {
        let rect = item.rect
        guard rect.width > 0 || rect.height > 0 else { return }
        drawShape(roundedRectPath(rect, radius: item.cornerRadius), item: item, in: context, scale: scale)
    }

    private static func drawEllipse(_ item: AnnotationItem, in context: CGContext, scale: CGFloat) {
        let rect = item.rect
        guard rect.width > 0 || rect.height > 0 else { return }
        drawShape(CGPath(ellipseIn: rect, transform: nil), item: item, in: context, scale: scale)
    }

    private static func drawShape(_ path: CGPath, item: AnnotationItem, in context: CGContext, scale: CGFloat) {
        context.saveGState()
        applyShadow(context, scale: scale)
        context.addPath(path)
        if item.filled {
            context.setFillColor(item.color.cgColor)
            context.fillPath()
        } else {
            context.setStrokeColor(item.color.cgColor)
            context.setLineWidth(item.lineWidth)
            context.setLineJoin(.round)
            context.strokePath()
        }
        context.restoreGState()
    }

    private static func drawHighlighter(_ item: AnnotationItem, in context: CGContext) {
        guard !item.points.isEmpty else { return }
        context.saveGState()
        context.setBlendMode(.multiply)
        context.setStrokeColor(item.color.withAlpha(min(item.color.alpha, 0.7)).cgColor)
        context.setLineWidth(highlighterWidth(item))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addPath(smoothPath(item.points))
        context.strokePath()
        context.restoreGState()
    }

    private static func drawPen(_ item: AnnotationItem, in context: CGContext) {
        guard !item.points.isEmpty else { return }
        context.saveGState()
        context.setStrokeColor(item.color.cgColor)
        context.setLineWidth(item.lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addPath(smoothPath(item.points))
        context.strokePath()
        context.restoreGState()
    }

    /// Quadratic curves through the midpoints of consecutive samples, which smooths mouse jitter.
    public static func smoothPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            path.addLine(to: points.last ?? first)
            return path
        }
        for index in 1..<(points.count - 1) {
            let control = points[index]
            let next = points[index + 1]
            path.addQuadCurve(to: CGPoint(x: (control.x + next.x) / 2, y: (control.y + next.y) / 2), control: control)
        }
        path.addLine(to: points[points.count - 1])
        return path
    }

    private static func drawText(_ item: AnnotationItem, in context: CGContext, scale: CGFloat) {
        guard !item.text.isEmpty else { return }
        let box = textBounds(of: item)
        let insets = textInsets(fontSize: item.fontSize)
        let textColor: RGBAColor
        context.saveGState()
        if item.textBackground {
            context.saveGState()
            applyShadow(context, scale: scale)
            context.setFillColor(item.color.cgColor)
            context.addPath(roundedRectPath(box, radius: min(box.height / 2, item.fontSize * 0.5)))
            context.fillPath()
            context.restoreGState()
            textColor = contrastingColor(for: item.color)
        } else {
            context.setShadow(offset: CGSize(width: 0, height: -scale), blur: 3 * scale, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35))
            textColor = item.color
        }
        let text = attributedText(item.text, fontSize: item.fontSize, color: textColor)
        let textRect = CGRect(
            x: box.minX + insets.width, y: box.minY + insets.height,
            width: box.width - insets.width * 2 + 1, height: box.height - insets.height * 2
        )
        context.translateBy(x: textRect.minX, y: textRect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let frame = CTFramesetterCreateFrame(
            framesetter, CFRange(location: 0, length: 0),
            CGPath(rect: CGRect(origin: .zero, size: textRect.size), transform: nil), nil
        )
        CTFrameDraw(frame, context)
        context.restoreGState()
    }

    private static func attributedText(_ text: String, fontSize: CGFloat, color: RGBAColor) -> CFAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): textFont(size: fontSize),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ]
        return NSAttributedString(string: text, attributes: attributes) as CFAttributedString
    }

    private static func drawCounter(_ item: AnnotationItem, number: Int, in context: CGContext, scale: CGFloat) {
        let radius = counterRadius(of: item)
        let circle = CGRect(x: item.start.x - radius, y: item.start.y - radius, width: radius * 2, height: radius * 2)
        context.saveGState()
        applyShadow(context, scale: scale)
        context.setFillColor(RGBAColor.white.cgColor)
        context.fillEllipse(in: circle)
        context.restoreGState()
        context.setFillColor(item.color.cgColor)
        let ring = max(1.5, radius * 0.1)
        context.fillEllipse(in: circle.insetBy(dx: ring, dy: ring))

        let font = textFont(size: (radius * 1.05).rounded())
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): contrastingColor(for: item.color).cgColor,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(number)", attributes: attributes) as CFAttributedString)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.saveGState()
        context.translateBy(x: item.start.x, y: item.start.y)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: -width / 2, y: -CTFontGetCapHeight(font) / 2)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private static func drawFilter(_ item: AnnotationItem, in context: CGContext, scale: CGFloat, imageHeight: Int) {
        let pointRect = item.rect
        guard pointRect.width >= 1, pointRect.height >= 1, let current = context.makeImage() else { return }
        let pixels = pixelRect(pointRect, scale: scale).intersection(CGRect(x: 0, y: 0, width: current.width, height: current.height))
        guard !pixels.isEmpty else { return }
        let patch: CGImage?
        if item.kind == .pixelate {
            patch = current.cropping(to: pixels).flatMap { pixelated($0, block: max(4, (item.lineWidth * 2.5 + 6) * scale)) }
        } else {
            let bottomLeft = CGRect(x: pixels.minX, y: CGFloat(imageHeight) - pixels.maxY, width: pixels.width, height: pixels.height)
            let filter = CIFilter(name: "CIGaussianBlur")
            filter?.setValue(CIImage(cgImage: current).clampedToExtent(), forKey: kCIInputImageKey)
            filter?.setValue((item.lineWidth * 2 + 8) * scale, forKey: kCIInputRadiusKey)
            patch = filter?.outputImage.flatMap {
                ciContext.createCGImage($0, from: bottomLeft, format: .RGBA8, colorSpace: current.colorSpace)
            }
        }
        guard let patch else { return }

        let drawRect = CGRect(x: pixels.minX / scale, y: pixels.minY / scale, width: pixels.width / scale, height: pixels.height / scale)
        context.saveGState()
        context.addPath(roundedRectPath(drawRect, radius: item.cornerRadius))
        context.clip()
        context.translateBy(x: drawRect.minX, y: drawRect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .none
        context.draw(patch, in: CGRect(origin: .zero, size: drawRect.size))
        context.restoreGState()
    }

    /// Averages each block by shrinking the patch, then scales it back up without smoothing.
    private static func pixelated(_ image: CGImage, block: CGFloat) -> CGImage? {
        let columns = max(1, Int((CGFloat(image.width) / block).rounded(.up)))
        let rows = max(1, Int((CGFloat(image.height) / block).rounded(.up)))
        let space = colorSpace(for: image)
        guard let small = makeContext(width: columns, height: rows, colorSpace: space) else { return nil }
        small.interpolationQuality = .high
        let coverage = CGSize(width: CGFloat(columns) * block, height: CGFloat(rows) * block)
        let factor = CGSize(width: CGFloat(columns) / coverage.width, height: CGFloat(rows) / coverage.height)
        small.draw(image, in: CGRect(
            x: 0, y: CGFloat(rows) - CGFloat(image.height) * factor.height,
            width: CGFloat(image.width) * factor.width, height: CGFloat(image.height) * factor.height
        ))
        guard let tiny = small.makeImage(), let large = makeContext(width: image.width, height: image.height, colorSpace: space) else { return nil }
        large.interpolationQuality = .none
        large.draw(tiny, in: CGRect(x: 0, y: CGFloat(image.height) - coverage.height, width: coverage.width, height: coverage.height))
        return large.makeImage()
    }

    private static func drawSpotlights(_ items: [AnnotationItem], bounds: CGRect, in context: CGContext) {
        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55))
        context.fill(bounds)
        context.setBlendMode(.clear)
        for item in items where item.rect.width > 0 && item.rect.height > 0 {
            context.addPath(roundedRectPath(item.rect, radius: item.cornerRadius))
            context.fillPath()
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    // MARK: Beautify

    private static func beautify(_ image: CGImage, document: AnnotationDocument, colorSpace: CGColorSpace) -> CGImage? {
        let layout = layout(for: document)
        let scale = max(document.scale, 1)
        let width = Int((layout.canvasSize.width * scale).rounded())
        let height = Int((layout.canvasSize.height * scale).rounded())
        guard let context = makeContext(width: width, height: height, colorSpace: colorSpace) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        let canvas = CGRect(origin: .zero, size: layout.canvasSize)
        let style = document.style
        let edge = style.background == .balanced || style.inset > 0 ? BeautifyBackdrop.edgeColor(of: image) : nil
        drawBackground(style.background, edgeColor: edge, in: context, canvas: canvas)

        let frame = layout.frameRect
        let radius = max(0, style.cornerRadius)
        let flush = FlushEdges(style.alignment)
        let rect = layout.imageRect
        func drawFrame(in context: CGContext) {
            if style.border > 0 {
                let rim = CGMutablePath()
                rim.addPath(framePath(frame.insetBy(dx: -style.border, dy: -style.border), radius: radius + style.border, flush: flush))
                rim.addPath(framePath(frame, radius: radius, flush: flush))
                context.addPath(rim)
                context.setFillColor(style.borderTone.color.cgColor)
                context.fillPath(using: .evenOdd)
            }
            if style.inset > 0, let edge {
                context.addPath(framePath(frame, radius: radius, flush: flush))
                context.setFillColor(edge.cgColor)
                context.fillPath()
            }
            context.saveGState()
            context.addPath(framePath(rect, radius: max(0, radius - max(0, style.inset)), flush: flush))
            context.clip()
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: 1, y: -1)
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(origin: .zero, size: rect.size))
            context.restoreGState()
        }
        if style.shadow, let shadow = dropShadow(depth: min(max(style.padding, 8), 48), canvas: canvas, scale: scale, colorSpace: colorSpace, content: drawFrame) {
            drawUpright(shadow, in: canvas, clippedTo: canvas, context: context)
        }
        drawFrame(in: context)
        return context.makeImage()
    }

    private static func drawBackground(_ background: BeautifyStyle.Background, edgeColor: RGBAColor?, in context: CGContext, canvas: CGRect) {
        switch background {
        case .none:
            break
        case .solid(let color):
            context.setFillColor(color.cgColor)
            context.fill(canvas)
        case .gradient(let from, let to):
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [from.cgColor, to.cgColor] as CFArray, locations: [0, 1]) {
                context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: canvas.maxX, y: canvas.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
        case .balanced:
            guard let edgeColor else { break }
            context.setFillColor(edgeColor.cgColor)
            context.fill(canvas)
        case .wallpaper(let id):
            // Wallpapers are soft glows with no fine detail, so a quarter-size rendering scaled up looks the same and draws far faster.
            let pixels = context.convertToDeviceSpace(CGSize(width: canvas.width, height: canvas.height))
            guard let wallpaper = BeautifyWallpaper.named(id),
                  let image = wallpaper.image(width: max(1, Int(abs(pixels.width) / 4)), height: max(1, Int(abs(pixels.height) / 4))) else { break }
            drawUpright(image, in: canvas, clippedTo: canvas, context: context)
        case .image(let url):
            guard let picture = BeautifyBackdrop.image(at: url) else { break }
            let fill = BeautifyBackdrop.aspectFill(CGSize(width: picture.width, height: picture.height), in: canvas)
            drawUpright(picture, in: fill, clippedTo: canvas, context: context)
        }
    }

    /// The frame's shadow on its own, drawn from a reduced copy of the frame since a blur this soft loses nothing at lower
    /// resolution and costs a fraction of a full-size shadow.
    private static func dropShadow(depth: CGFloat, canvas: CGRect, scale: CGFloat, colorSpace: CGColorSpace, content: (CGContext) -> Void) -> CGImage? {
        let blur = depth * 0.9 * scale
        let reduction = min(4, max(1, blur / 6))
        let width = max(1, Int((canvas.width * scale / reduction).rounded(.up)))
        let height = max(1, Int((canvas.height * scale / reduction).rounded(.up)))
        guard let mask = makeContext(width: width, height: height, colorSpace: colorSpace),
              let shadow = makeContext(width: width * 2, height: height, colorSpace: colorSpace) else { return nil }
        mask.translateBy(x: 0, y: CGFloat(height))
        mask.scaleBy(x: scale / reduction, y: -scale / reduction)
        content(mask)
        guard let silhouette = mask.makeImage() else { return nil }
        // Drawn in the right half with the shadow thrown into the left half, so only the shadow is kept.
        shadow.setShadow(
            offset: CGSize(width: -CGFloat(width), height: -depth * 0.3 * scale / reduction), blur: blur / reduction,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.38)
        )
        shadow.draw(silhouette, in: CGRect(x: width, y: 0, width: width, height: height))
        return shadow.makeImage()?.cropping(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Draws an image the right way up in the flipped space beautify draws in.
    private static func drawUpright(_ image: CGImage, in rect: CGRect, clippedTo clip: CGRect, context: CGContext) {
        context.saveGState()
        context.clip(to: clip)
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    /// Edges of the frame that sit against the canvas edge, where its corners stay square.
    struct FlushEdges: Equatable {
        var top = false, bottom = false, left = false, right = false

        init(_ alignment: BeautifyStyle.Alignment) {
            left = alignment.horizontal < 0
            right = alignment.horizontal > 0
            top = alignment.vertical < 0
            bottom = alignment.vertical > 0
        }
    }

    /// A rounded rect, in the flipped (y down) space beautify draws in, with square corners on flush edges.
    static func framePath(_ rect: CGRect, radius: CGFloat, flush: FlushEdges) -> CGPath {
        let r = min(radius, rect.width / 2, rect.height / 2)
        guard r > 0 else { return CGPath(rect: rect, transform: nil) }
        let topLeft = flush.top || flush.left ? 0 : r
        let topRight = flush.top || flush.right ? 0 : r
        let bottomRight = flush.bottom || flush.right ? 0 : r
        let bottomLeft = flush.bottom || flush.left ? 0 : r
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + topLeft, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: topRight)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: bottomRight)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: bottomLeft)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: topLeft)
        path.closeSubpath()
        return path
    }

    // MARK: Helpers

    private static func applyShadow(_ context: CGContext, scale: CGFloat) {
        context.setShadow(offset: CGSize(width: 0, height: -scale), blur: 4 * scale, color: shadowColor)
    }

    private static func pixelScale(_ document: AnnotationDocument, _ image: CGImage) -> CGFloat {
        guard document.size.width > 0 else { return max(document.scale, 1) }
        return CGFloat(image.width) / document.size.width
    }

    /// Point rect to an integral pixel rect, top-left origin.
    static func pixelRect(_ rect: CGRect, scale: CGFloat) -> CGRect {
        CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale).integral
    }

    public static func pointsBounds(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .null }
        var rect = CGRect(origin: first, size: .zero)
        for point in points.dropFirst() {
            rect = rect.union(CGRect(origin: point, size: .zero))
        }
        return rect
    }

    private static func colorSpace(for image: CGImage) -> CGColorSpace {
        if let space = image.colorSpace, space.model == .rgb, space.supportsOutput {
            return space
        }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }

    private static func makeContext(width: Int, height: Int, colorSpace: CGColorSpace) -> CGContext? {
        guard width > 0, height > 0 else { return nil }
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }
}
