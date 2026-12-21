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
        guard let framed = renderFramed(document, baseImage: baseImage) else { return nil }
        guard !document.isNativeSize else { return framed }
        let size = ImageResize.pixels(base: CGSize(width: framed.width, height: framed.height), scale: document.outputScale)
        return resized(framed, width: Int(size.width), height: Int(size.height))
    }

    /// The pixel size render gives: the framed canvas at the document's scale, then resized.
    public static func outputPixelSize(for document: AnnotationDocument) -> CGSize {
        ImageResize.pixels(base: framedPixelSize(for: document), scale: document.outputScale)
    }

    /// The pixel size of the cropped and framed image before any resize.
    public static func framedPixelSize(for document: AnnotationDocument) -> CGSize {
        let size = layout(for: document).canvasSize
        let scale = max(document.scale, 1)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    /// Annotations, crop and beautify, before the export is resized.
    private static func renderFramed(_ document: AnnotationDocument, baseImage: CGImage) -> CGImage? {
        guard let annotated = renderAnnotated(document, baseImage: baseImage) else { return nil }
        let visible = document.visibleRect
        let canvas = document.canvasRect
        let cropped: CGImage
        if visible == canvas {
            cropped = annotated
        } else {
            let inCanvas = visible.offsetBy(dx: -canvas.minX, dy: -canvas.minY)
            guard let image = annotated.cropping(to: pixelRect(inCanvas, scale: pixelScale(document, baseImage))) else { return nil }
            cropped = image
        }
        guard document.style.enabled else { return cropped }
        return beautify(cropped, document: document, colorSpace: colorSpace(for: baseImage))
    }

    /// The whole canvas, the turned base image on it and every item drawn on top, uncropped and without beautify.
    public static func renderAnnotated(_ document: AnnotationDocument, baseImage: CGImage) -> CGImage? {
        let scale = pixelScale(document, baseImage)
        let canvas = document.canvasRect
        let pixels = CGSize(width: (canvas.width * scale).rounded(), height: (canvas.height * scale).rounded())
        guard pixels.width.isFinite, pixels.height.isFinite, pixels.width * pixels.height <= maxCanvasPixels else { return nil }
        let width = Int(pixels.width)
        let height = Int(pixels.height)
        guard let context = makeContext(width: width, height: height, colorSpace: colorSpace(for: baseImage)) else { return nil }
        context.interpolationQuality = .high
        if let fill = document.canvasFill, !document.canvasPadding.isZero {
            context.setFillColor(fill.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -canvas.minX, y: -canvas.minY)
        drawTurned(baseImage, stored: document.size, orientation: document.orientation, in: context)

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
            case .counter: drawCounter(item, label: document.counterLabel(of: item), in: context, scale: scale)
            case .pixelate, .blur: drawFilter(item, in: context, scale: scale, canvasOrigin: canvas.origin, imageHeight: height)
            case .blackout: drawBlackout(item, in: context)
            case .image: drawImageLayer(item, in: context)
            case .spotlight:
                guard !spotlightDrawn else { continue }
                spotlightDrawn = true
                drawSpotlights(document.items.filter { $0.kind == .spotlight }, bounds: canvas, in: context)
            }
        }
        return context.makeImage()
    }

    public static func layout(for document: AnnotationDocument) -> Layout {
        layout(contentSize: document.visibleRect.size, style: document.style, scale: document.scale)
    }

    /// Where content of a size sits once framed by style, in points; scale is pixels per point, for whole-pixel edges.
    public static func layout(contentSize visible: CGSize, style: BeautifyStyle, scale: CGFloat) -> Layout {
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
        let scale = max(scale, 1)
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
            if item.control == nil && item.arrowStyle == .standard {
                let head = arrowHead(for: item)
                return item.rect.insetBy(dx: -head.halfWidth - item.lineWidth, dy: -head.halfWidth - item.lineWidth)
            }
            let shape = arrowShape(item)
            var box = shape.heads?.boundingBoxOfPath ?? .null
            if let shaft = shape.shaft {
                box = box.union(shaft.boundingBoxOfPath.insetBy(dx: -item.lineWidth / 2, dy: -item.lineWidth / 2))
            }
            return box.isNull ? item.rect : box.insetBy(dx: -item.lineWidth / 2, dy: -item.lineWidth / 2)
        case .line:
            return item.rect.insetBy(dx: -item.lineWidth, dy: -item.lineWidth)
        case .rectangle, .ellipse, .pixelate, .blur, .spotlight, .blackout, .image:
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
        item.bandHeight ?? max(12, item.lineWidth * 4.5)
    }

    /// The system font at a weight. CTFont is toll-free bridged to NSFont, so the editor types in exactly this font.
    public static func textFont(size: CGFloat, weight: AnnotationItem.TextWeight = .bold) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let traits = [kCTFontWeightTrait: weight.trait] as CFDictionary
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), [kCTFontTraitsAttribute: traits] as CFDictionary)
        return CTFontCreateWithFontDescriptor(descriptor, size, nil)
    }

    /// Padding between the text and the edge of its box, also used without a background so the box doesn't jump.
    public static func textInsets(fontSize: CGFloat) -> CGSize {
        CGSize(width: (fontSize * 0.45).rounded(), height: (fontSize * 0.22).rounded())
    }

    public static func textBounds(of item: AnnotationItem) -> CGRect {
        let insets = textInsets(fontSize: item.fontSize)
        let size = textSize(item.text.isEmpty ? " " : item.text, fontSize: item.fontSize, weight: item.fontWeight)
        return CGRect(x: item.start.x, y: item.start.y, width: size.width + insets.width * 2, height: size.height + insets.height * 2)
    }

    public static func textSize(_ text: String, fontSize: CGFloat, weight: AnnotationItem.TextWeight = .bold) -> CGSize {
        let framesetter = CTFramesetterCreateWithAttributedString(attributedText(text, fontSize: fontSize, weight: weight, alignment: .left, color: .black))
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

    /// Outline drawn behind outlined text, as a fraction of the font size; half of it shows outside the letters.
    public static let textOutlineWidth: CGFloat = 0.13

    public static func dotRadius(of item: AnnotationItem) -> CGFloat {
        item.lineWidth * 1.25 + 2
    }

    // MARK: Items

    private static func drawArrow(_ item: AnnotationItem, in context: CGContext, scale: CGFloat) {
        let shape = arrowShape(item)
        guard shape.shaft != nil || shape.heads != nil else { return }
        context.saveGState()
        applyShadow(context, scale: scale)
        context.setAlpha(item.color.alpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        let color = item.color.withAlpha(1).cgColor
        context.setFillColor(color)
        context.setStrokeColor(color)
        context.setLineJoin(.round)
        if let shaft = shape.shaft {
            context.setLineWidth(item.lineWidth)
            context.setLineCap(.round)
            context.setLineDash(phase: 0, lengths: item.dash.pattern(lineWidth: item.lineWidth))
            context.addPath(shaft)
            context.strokePath()
            context.setLineDash(phase: 0, lengths: [])
        }
        if let heads = shape.heads {
            context.setLineWidth(max(1, item.lineWidth * (item.arrowStyle == .standard ? 0.55 : 0.35)))
            context.addPath(heads)
            context.drawPath(using: .fillStroke)
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    struct ArrowShape {
        /// Stroked at the line width, dashed when the item is.
        var shaft: CGPath?
        /// Filled and outlined with a round join.
        var heads: CGPath?
    }

    static func arrowShape(_ item: AnnotationItem) -> ArrowShape {
        let control = ArrowGeometry.control(of: item)
        let lengths = ArrowGeometry.arcLengths(start: item.start, control: control, end: item.end)
        let total = lengths.last ?? 0
        guard total >= 1 else { return ArrowShape() }
        let endDirection = ArrowGeometry.tangent(at: 1, start: item.start, control: control, end: item.end)
        func segment(_ from: CGFloat, _ to: CGFloat) -> CGPath {
            ArrowGeometry.segment(from: from, to: to, start: item.start, control: control, end: item.end)
        }
        switch item.arrowStyle {
        case .standard:
            return ArrowShape(heads: item.control == nil ? arrowPath(item) : taperedCurve(item, control: control, lengths: lengths))
        case .filled, .double:
            let isDouble = item.arrowStyle == .double
            let length = min(item.lineWidth * 2.4 + 9, total * (isDouble ? 0.34 : 0.5))
            let heads = CGMutablePath()
            heads.addPath(solidHead(tip: item.end, direction: endDirection, length: length))
            var from: CGFloat = 0
            if isDouble {
                let startDirection = ArrowGeometry.tangent(at: 0, start: item.start, control: control, end: item.end)
                heads.addPath(solidHead(tip: item.start, direction: CGPoint(x: -startDirection.x, y: -startDirection.y), length: length))
                from = ArrowGeometry.t(atDistance: length * 0.6, in: lengths)
            }
            let to = ArrowGeometry.t(atDistance: total - length * 0.6, in: lengths)
            return ArrowShape(shaft: segment(from, to), heads: heads)
        case .dot:
            let radius = dotRadius(of: item)
            let dot = CGPath(ellipseIn: CGRect(x: item.end.x - radius, y: item.end.y - radius, width: radius * 2, height: radius * 2), transform: nil)
            return ArrowShape(shaft: segment(0, 1), heads: dot)
        }
    }

    /// A solid head with a shallow notch in its base.
    private static func solidHead(tip: CGPoint, direction: CGPoint, length: CGFloat) -> CGPath {
        let normal = CGPoint(x: -direction.y, y: direction.x)
        let halfWidth = length * 0.62
        func back(_ distance: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: tip.x - direction.x * distance + normal.x * side, y: tip.y - direction.y * distance + normal.y * side)
        }
        let path = CGMutablePath()
        path.addLines(between: [tip, back(length, -halfWidth), back(length * 0.8, 0), back(length, halfWidth)])
        path.closeSubpath()
        return path
    }

    /// The tapered arrow bent along its curve: the shaft follows the curve and the head points along its last stretch.
    private static func taperedCurve(_ item: AnnotationItem, control: CGPoint, lengths: [CGFloat]) -> CGPath {
        let total = lengths.last ?? 0
        let headLength = min(item.lineWidth * 3.4 + 10, total * 0.7)
        let halfWidth = headLength * 0.6
        let tail = item.lineWidth * 0.2
        let neck = max(item.lineWidth * 0.6, 1)
        let direction = ArrowGeometry.tangent(at: 1, start: item.start, control: control, end: item.end)
        let normal = CGPoint(x: -direction.y, y: direction.x)
        func back(_ distance: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: item.end.x - direction.x * distance + normal.x * side, y: item.end.y - direction.y * distance + normal.y * side)
        }
        let shaftLength = max(total - headLength * 0.78, 0)
        let steps = 32
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for index in 0..<steps {
            let distance = shaftLength * CGFloat(index) / CGFloat(steps)
            let t = ArrowGeometry.t(atDistance: distance, in: lengths)
            let point = ArrowGeometry.point(at: t, start: item.start, control: control, end: item.end)
            let tangent = ArrowGeometry.tangent(at: t, start: item.start, control: control, end: item.end)
            let width = tail + (neck - tail) * distance / max(shaftLength, 0.001)
            left.append(CGPoint(x: point.x + tangent.y * width, y: point.y - tangent.x * width))
            right.append(CGPoint(x: point.x - tangent.y * width, y: point.y + tangent.x * width))
        }
        left.append(back(headLength * 0.78, -neck))
        right.append(back(headLength * 0.78, neck))
        let path = CGMutablePath()
        path.addLines(between: left + [back(headLength, -halfWidth), item.end, back(headLength, halfWidth)] + right.reversed())
        path.closeSubpath()
        return path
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
        context.setLineDash(phase: 0, lengths: item.dash.pattern(lineWidth: item.lineWidth))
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
            if item.dash != .solid {
                context.setLineCap(.round)
                context.setLineDash(phase: 0, lengths: item.dash.pattern(lineWidth: item.lineWidth))
            }
            context.strokePath()
        }
        context.restoreGState()
    }

    private static func drawBlackout(_ item: AnnotationItem, in context: CGContext) {
        let rect = item.rect
        guard rect.width > 0, rect.height > 0 else { return }
        context.saveGState()
        context.setFillColor(item.color.withAlpha(1).cgColor)
        context.addPath(roundedRectPath(rect, radius: item.cornerRadius))
        context.fillPath()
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
        let textColor = textInkColor(of: item)
        context.saveGState()
        let plate = roundedRectPath(box, radius: plateRadius(of: item, box: box))
        switch item.textStyle {
        case .pill:
            context.saveGState()
            applyShadow(context, scale: scale)
            context.setFillColor(item.color.cgColor)
            context.addPath(plate)
            context.fillPath()
            context.restoreGState()
        case .marker:
            context.setFillColor(item.color.withAlpha(item.color.alpha * 0.45).cgColor)
            context.addPath(plate)
            context.fillPath()
        case .boxed:
            let rim = boxedRimWidth(fontSize: item.fontSize)
            context.saveGState()
            context.setAlpha(item.color.alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.saveGState()
            applyShadow(context, scale: scale)
            context.setFillColor(counterInterior(for: item.color).cgColor)
            context.addPath(plate)
            context.fillPath()
            context.restoreGState()
            context.setStrokeColor(item.color.withAlpha(1).cgColor)
            context.setLineWidth(rim)
            context.addPath(roundedRectPath(box.insetBy(dx: rim / 2, dy: rim / 2), radius: max(0, plateRadius(of: item, box: box) - rim / 2)))
            context.strokePath()
            context.endTransparencyLayer()
            context.restoreGState()
        case .caption:
            context.saveGState()
            applyShadow(context, scale: scale)
            context.setFillColor(captionPlate.withAlpha(captionPlate.alpha * item.color.alpha).cgColor)
            context.addPath(plate)
            context.fillPath()
            context.restoreGState()
        case .shadowed:
            context.setShadow(offset: CGSize(width: 0, height: -scale), blur: 3 * scale, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35))
        case .plain, .outlined:
            break
        }
        let textRect = CGRect(
            x: box.minX + insets.width, y: box.minY + insets.height,
            width: box.width - insets.width * 2 + 1, height: box.height - insets.height * 2
        )
        context.translateBy(x: textRect.minX, y: textRect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        func drawFrame(_ text: CFAttributedString) {
            let framesetter = CTFramesetterCreateWithAttributedString(text)
            let frame = CTFramesetterCreateFrame(
                framesetter, CFRange(location: 0, length: 0),
                CGPath(rect: CGRect(origin: .zero, size: textRect.size), transform: nil), nil
            )
            CTFrameDraw(frame, context)
        }
        if item.textStyle == .outlined {
            context.setAlpha(item.color.alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.setLineJoin(.round)
            let outline = contrastingColor(for: item.color)
            drawFrame(attributedText(item.text, fontSize: item.fontSize, weight: item.fontWeight, alignment: item.textAlignment, color: outline, outline: outline))
            drawFrame(attributedText(item.text, fontSize: item.fontSize, weight: item.fontWeight, alignment: item.textAlignment, color: item.color.withAlpha(1)))
            context.endTransparencyLayer()
        } else {
            drawFrame(attributedText(item.text, fontSize: item.fontSize, weight: item.fontWeight, alignment: item.textAlignment, color: textColor))
        }
        context.restoreGState()
    }

    /// The colour the letters are filled with in the item's style.
    public static func textInkColor(of item: AnnotationItem) -> RGBAColor {
        switch item.textStyle {
        case .plain, .shadowed, .outlined:
            return item.color
        case .pill:
            return contrastingColor(for: item.color)
        case .marker:
            return RGBAColor(hex: 0x16181D, alpha: item.color.alpha)
        case .boxed:
            return item.color
        case .caption:
            // Dark ink would vanish on the dark plate, so it turns white there.
            return item.color.luminance < 0.3 ? RGBAColor.white.withAlpha(item.color.alpha) : item.color
        }
    }

    /// Corner radius of the plate behind text: a capsule for the label, softer corners for the boxes.
    public static func plateRadius(of item: AnnotationItem, box: CGRect) -> CGFloat {
        switch item.textStyle {
        case .pill: min(box.height / 2, item.fontSize * 0.5)
        case .marker: min(box.height / 2, item.fontSize * 0.16)
        case .boxed, .caption: min(box.height / 2, item.fontSize * 0.3)
        case .plain, .outlined, .shadowed: 0
        }
    }

    static func boxedRimWidth(fontSize: CGFloat) -> CGFloat {
        max(1.5, (fontSize * 0.08).rounded(.toNearestOrEven))
    }

    /// The caption plate: near-black glass.
    static let captionPlate = RGBAColor(red: 0.07, green: 0.075, blue: 0.09, alpha: 0.82)

    /// Text in the annotation font; with outline set, only the outline is drawn, at textOutlineWidth.
    private static func attributedText(
        _ text: String, fontSize: CGFloat, weight: AnnotationItem.TextWeight, alignment: AnnotationItem.TextAlignment,
        color: RGBAColor, outline: RGBAColor? = nil
    ) -> CFAttributedString {
        var value: CTTextAlignment = switch alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        }
        let paragraph = withUnsafePointer(to: &value) { pointer in
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: pointer)
            return CTParagraphStyleCreate(&setting, 1)
        }
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): textFont(size: fontSize, weight: weight),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
        ]
        if let outline {
            attributes[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = textOutlineWidth * 100
            attributes[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = outline.cgColor
        }
        return NSAttributedString(string: text, attributes: attributes) as CFAttributedString
    }

    private static func drawCounter(_ item: AnnotationItem, label: String, in context: CGContext, scale: CGFloat) {
        let radius = counterRadius(of: item)
        let circle = CGRect(x: item.start.x - radius, y: item.start.y - radius, width: radius * 2, height: radius * 2)
        let labelColor: RGBAColor
        switch item.counterStyle {
        case .filled:
            context.saveGState()
            applyShadow(context, scale: scale)
            context.setFillColor(RGBAColor.white.cgColor)
            context.fillEllipse(in: circle)
            context.restoreGState()
            context.setFillColor(item.color.cgColor)
            let ring = max(1.5, radius * 0.1)
            context.fillEllipse(in: circle.insetBy(dx: ring, dy: ring))
            labelColor = contrastingColor(for: item.color)
        case .outlined:
            let ring = max(2, radius * 0.16)
            context.saveGState()
            applyShadow(context, scale: scale)
            context.setFillColor(counterInterior(for: item.color).cgColor)
            context.fillEllipse(in: circle)
            context.restoreGState()
            context.setStrokeColor(item.color.cgColor)
            context.setLineWidth(ring)
            context.strokeEllipse(in: circle.insetBy(dx: ring / 2, dy: ring / 2))
            labelColor = item.color.withAlpha(1)
        }

        let fit: CGFloat = switch label.count {
        case ...1: 1.05
        case 2: 0.86
        default: 0.66
        }
        let font = textFont(size: (radius * fit).rounded())
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): labelColor.cgColor,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: attributes) as CFAttributedString)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.saveGState()
        context.translateBy(x: item.start.x, y: item.start.y)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: -width / 2, y: -CTFontGetCapHeight(font) / 2)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    /// The inside of an outlined counter: white, or ink when the ring is too light to show on white.
    public static func counterInterior(for color: RGBAColor) -> RGBAColor {
        color.luminance > 0.62 ? RGBAColor(hex: 0x1D1F24) : .white
    }

    private static func drawFilter(_ item: AnnotationItem, in context: CGContext, scale: CGFloat, canvasOrigin: CGPoint, imageHeight: Int) {
        let pointRect = item.rect.offsetBy(dx: -canvasOrigin.x, dy: -canvasOrigin.y)
        guard pointRect.width >= 1, pointRect.height >= 1, let current = context.makeImage() else { return }
        let pixels = pixelRect(pointRect, scale: scale).intersection(CGRect(x: 0, y: 0, width: current.width, height: current.height))
        guard !pixels.isEmpty else { return }
        let patch: CGImage?
        if item.filterMode == .secure {
            // Nothing from the pixels underneath reaches the output but their one mean colour: the blocks are a
            // pattern drawn from the item's own random seed, so there's nothing in them to reverse.
            let radius = (item.lineWidth * 2 + 8) * scale
            let block = item.kind == .pixelate ? max(4, (item.lineWidth * 2.5 + 6) * scale) : max(3, radius * 0.45)
            let pattern = current.cropping(to: pixels).flatMap { patch in
                securePattern(width: patch.width, height: patch.height, block: block, mean: meanColor(of: patch), seed: item.noiseSeed ?? 0, colorSpace: colorSpace(for: patch))
            }
            if item.kind == .pixelate {
                patch = pattern
            } else {
                let filter = CIFilter(name: "CIGaussianBlur")
                filter?.setValue(radius, forKey: kCIInputRadiusKey)
                filter?.setValue(pattern.map { CIImage(cgImage: $0).clampedToExtent() }, forKey: kCIInputImageKey)
                patch = pattern.flatMap { pattern in
                    filter?.outputImage.flatMap {
                        ciContext.createCGImage($0, from: CGRect(x: 0, y: 0, width: pattern.width, height: pattern.height), format: .RGBA8, colorSpace: current.colorSpace)
                    }
                }
            }
        } else if item.kind == .pixelate {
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

        let drawRect = CGRect(
            x: pixels.minX / scale + canvasOrigin.x, y: pixels.minY / scale + canvasOrigin.y, width: pixels.width / scale, height: pixels.height / scale
        )
        context.saveGState()
        context.addPath(roundedRectPath(drawRect, radius: item.cornerRadius))
        context.clip()
        context.translateBy(x: drawRect.minX, y: drawRect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .none
        context.draw(patch, in: CGRect(origin: .zero, size: drawRect.size))
        context.restoreGState()
    }

    /// Draws a stored picture turned by orientation over the turned rect at the origin, in the flipped document space.
    private static func drawTurned(_ image: CGImage, stored: CGSize, orientation: ImageOrientation, in context: CGContext) {
        context.saveGState()
        context.concatenate(orientation.transform(for: stored))
        context.translateBy(x: 0, y: stored.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: stored))
        context.restoreGState()
    }

    /// An image layer's picture, turned by its orientation and stretched over its rect.
    private static func drawImageLayer(_ item: AnnotationItem, in context: CGContext) {
        let rect = item.rect
        guard rect.width >= 1, rect.height >= 1, let url = item.imageURL, let image = LayerImages.image(at: url) else { return }
        let stored = CGSize(width: image.width, height: image.height)
        let turned = item.imageOrientation.size(for: stored)
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / turned.width, y: rect.height / turned.height)
        drawTurned(image, stored: stored, orientation: item.imageOrientation, in: context)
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

    /// How far a secure block's shade moves from the mean, out of 255.
    static let blockJitter = 44

    /// The average colour of an image, premultiplied RGBA bytes, rounded.
    static func meanColor(of image: CGImage) -> [UInt8] {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colorSpace(for: image), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn, width * height > 0 else { return [0, 0, 0, 255] }
        var sums = [Int](repeating: 0, count: 4)
        for index in stride(from: 0, to: bytes.count, by: 4) {
            for channel in 0..<4 { sums[channel] += Int(bytes[index + channel]) }
        }
        let count = width * height
        return sums.map { UInt8((Double($0) / Double(count)).rounded()) }
    }

    /// Blocks of the mean colour, each shaded and tinted by the seed alone.
    static func securePattern(width: Int, height: Int, block: CGFloat, mean: [UInt8], seed: UInt32, colorSpace: CGColorSpace) -> CGImage? {
        let columns = max(1, Int((CGFloat(width) / block).rounded(.up)))
        let rows = max(1, Int((CGFloat(height) / block).rounded(.up)))
        guard let small = makeContext(width: columns, height: rows, colorSpace: colorSpace), let data = small.data else { return nil }
        var noise = NoiseGenerator(seed: UInt64(seed))
        let bytes = data.bindMemory(to: UInt8.self, capacity: small.bytesPerRow * rows)
        let alpha = Int(mean[3])
        for row in 0..<rows {
            for column in 0..<columns {
                let offset = row * small.bytesPerRow + column * 4
                let shade = noise.next(below: blockJitter * 2 + 1) - blockJitter
                for channel in 0..<3 {
                    let tint = noise.next(below: 13) - 6
                    bytes[offset + channel] = UInt8(min(max(Int(mean[channel]) + shade + tint, 0), alpha))
                }
                bytes[offset + 3] = UInt8(alpha)
            }
        }
        guard let tiny = small.makeImage(), let large = makeContext(width: width, height: height, colorSpace: colorSpace) else { return nil }
        large.interpolationQuality = .none
        let coverage = CGSize(width: CGFloat(columns) * block, height: CGFloat(rows) * block)
        large.draw(tiny, in: CGRect(x: 0, y: CGFloat(height) - coverage.height, width: coverage.width, height: coverage.height))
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

    /// The most pixels a framed canvas may have: twice what a stitched capture may reach, room for its padding.
    static let maxCanvasPixels = CGFloat(1 << 29)

    private static func beautify(_ image: CGImage, document: AnnotationDocument, colorSpace: CGColorSpace) -> CGImage? {
        let layout = layout(for: document)
        let scale = max(document.scale, 1)
        let pixels = CGSize(width: (layout.canvasSize.width * scale).rounded(), height: (layout.canvasSize.height * scale).rounded())
        guard pixels.width.isFinite, pixels.height.isFinite, pixels.width * pixels.height <= maxCanvasPixels else { return nil }
        let width = Int(pixels.width)
        let height = Int(pixels.height)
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

    static func drawBackground(_ background: BeautifyStyle.Background, edgeColor: RGBAColor?, in context: CGContext, canvas: CGRect) {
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
    static func dropShadow(depth: CGFloat, canvas: CGRect, scale: CGFloat, colorSpace: CGColorSpace, content: (CGContext) -> Void) -> CGImage? {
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
    static func drawUpright(_ image: CGImage, in rect: CGRect, clippedTo clip: CGRect, context: CGContext) {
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

    /// The image redrawn at a new pixel size with high-quality resampling.
    private static func resized(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard CGFloat(width) * CGFloat(height) <= maxCanvasPixels,
              let context = makeContext(width: width, height: height, colorSpace: colorSpace(for: image)) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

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

    static func makeContext(width: Int, height: Int, colorSpace: CGColorSpace) -> CGContext? {
        guard width > 0, height > 0 else { return nil }
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }
}
