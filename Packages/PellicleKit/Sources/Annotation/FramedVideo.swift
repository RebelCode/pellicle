import CoreGraphics
import CoreImage
import Foundation

/// Beautify for a recording. The background, frame and shadow are drawn once at the output size, then every frame is
/// scaled into the frame's rounded opening, so the picture matches what Beautify makes of a screenshot.
/// Immutable after init; CIImage is safe to share across the threads a video composition renders on.
public final class FramedVideo: @unchecked Sendable {
    /// Where the recording sits, in its own pixels.
    public let layout: AnnotationRenderer.Layout
    /// Pixel size of every composed frame.
    public let outputSize: CGSize
    private let backdrop: CIImage
    private let mask: CIImage
    /// The opening the frame fills, in output pixels with the origin at the bottom left, as Core Image counts.
    private let opening: CGRect

    /// The framed canvas for a recording of contentSize pixels, sides rounded up to even so the video encoders take it.
    public static func canvasSize(contentSize: CGSize, style: BeautifyStyle) -> CGSize {
        let canvas = layout(contentSize: contentSize, style: style).canvasSize
        return CGSize(width: even(canvas.width), height: even(canvas.height))
    }

    /// Where the recording sits on the framed canvas, as fractions of the canvas from its top-left corner.
    public static func contentRect(contentSize: CGSize, style: BeautifyStyle) -> CGRect {
        let layout = layout(contentSize: contentSize, style: style)
        let canvas = layout.canvasSize, image = layout.imageRect
        guard canvas.width > 0, canvas.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return CGRect(x: image.minX / canvas.width, y: image.minY / canvas.height, width: image.width / canvas.width, height: image.height / canvas.height)
    }

    /// Nil when either size is empty. outputSize defaults to the canvas size; a smaller one scales the whole picture down.
    /// edgeColor is the recording's edge colour, needed for the balanced background and the inset band.
    public init?(style: BeautifyStyle, contentSize: CGSize, outputSize: CGSize? = nil, edgeColor: RGBAColor?) {
        let style = Self.framing(style)
        let layout = Self.layout(contentSize: contentSize, style: style)
        let output = outputSize ?? Self.canvasSize(contentSize: contentSize, style: style)
        let width = Int(output.width.rounded())
        let height = Int(output.height.rounded())
        guard contentSize.width > 0, contentSize.height > 0, width > 0, height > 0 else { return nil }
        let scale = min(CGFloat(width) / layout.canvasSize.width, CGFloat(height) / layout.canvasSize.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let backdrop = Self.drawBackdrop(style: style, layout: layout, width: width, height: height, scale: scale, edgeColor: edgeColor, space: space),
              let mask = Self.drawMask(style: style, layout: layout, width: width, height: height, scale: scale, space: space) else { return nil }
        self.layout = layout
        self.outputSize = CGSize(width: width, height: height)
        self.backdrop = CIImage(cgImage: backdrop)
        self.mask = CIImage(cgImage: mask)
        let image = layout.imageRect
        opening = CGRect(x: image.minX * scale, y: CGFloat(height) - image.maxY * scale, width: image.width * scale, height: image.height * scale)
    }

    /// The frame scaled into the opening over the backdrop, whatever the frame's extent.
    public func compose(_ frame: CIImage) -> CIImage {
        let canvas = CGRect(origin: .zero, size: outputSize)
        let extent = frame.extent
        guard extent.width > 0, extent.height > 0, !extent.isInfinite else { return backdrop.cropped(to: canvas) }
        let placement = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(CGAffineTransform(scaleX: opening.width / extent.width, y: opening.height / extent.height))
            .concatenating(CGAffineTransform(translationX: opening.minX, y: opening.minY))
        // Clamped before scaling so the edge pixels stay solid instead of fading into the backdrop.
        let placed = frame.clampedToExtent().transformed(by: placement, highQualityDownsample: true).cropped(to: opening)
        return placed
            .applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: backdrop, kCIInputMaskImageKey: mask])
            .cropped(to: canvas)
    }

    /// A recording has no transparency to show through, so it's always framed, at one point per pixel.
    private static func framing(_ style: BeautifyStyle) -> BeautifyStyle {
        var style = style.sanitized()
        style.enabled = true
        return style
    }

    private static func layout(contentSize: CGSize, style: BeautifyStyle) -> AnnotationRenderer.Layout {
        AnnotationRenderer.layout(contentSize: contentSize, style: framing(style), scale: 1)
    }

    private static func even(_ value: CGFloat) -> CGFloat {
        max(2, (value / 2).rounded(.up) * 2)
    }

    /// Everything but the recording: background, shadow, border and inset band, with the opening filled black.
    private static func drawBackdrop(
        style: BeautifyStyle, layout: AnnotationRenderer.Layout, width: Int, height: Int, scale: CGFloat, edgeColor: RGBAColor?, space: CGColorSpace
    ) -> CGImage? {
        guard let context = flippedContext(width: width, height: height, scale: scale, space: space) else { return nil }
        // The background covers the whole output, so a canvas a pixel short of it after rounding leaves no seam.
        let canvas = CGRect(x: 0, y: 0, width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        AnnotationRenderer.drawBackground(style.background, edgeColor: edgeColor, in: context, canvas: canvas)
        let flush = AnnotationRenderer.FlushEdges(style.alignment)
        let radius = max(0, style.cornerRadius)
        func drawFrame(in context: CGContext) {
            let frame = layout.frameRect
            if style.border > 0 {
                let rim = CGMutablePath()
                rim.addPath(AnnotationRenderer.framePath(frame.insetBy(dx: -style.border, dy: -style.border), radius: radius + style.border, flush: flush))
                rim.addPath(AnnotationRenderer.framePath(frame, radius: radius, flush: flush))
                context.addPath(rim)
                context.setFillColor(style.borderTone.color.cgColor)
                context.fillPath(using: .evenOdd)
            }
            if style.inset > 0, let edgeColor {
                context.addPath(AnnotationRenderer.framePath(frame, radius: radius, flush: flush))
                context.setFillColor(edgeColor.cgColor)
                context.fillPath()
            }
            context.addPath(AnnotationRenderer.framePath(layout.imageRect, radius: max(0, radius - max(0, style.inset)), flush: flush))
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            context.fillPath()
        }
        if style.shadow, let shadow = AnnotationRenderer.dropShadow(
            depth: min(max(style.padding, 8), 48), canvas: canvas, scale: scale, colorSpace: space, content: drawFrame
        ) {
            AnnotationRenderer.drawUpright(shadow, in: canvas, clippedTo: canvas, context: context)
        }
        drawFrame(in: context)
        return context.makeImage()
    }

    /// Opaque where the recording shows: its rounded rect, square on flush edges.
    private static func drawMask(style: BeautifyStyle, layout: AnnotationRenderer.Layout, width: Int, height: Int, scale: CGFloat, space: CGColorSpace) -> CGImage? {
        guard let context = flippedContext(width: width, height: height, scale: scale, space: space) else { return nil }
        let radius = max(0, max(0, style.cornerRadius) - max(0, style.inset))
        context.addPath(AnnotationRenderer.framePath(layout.imageRect, radius: radius, flush: AnnotationRenderer.FlushEdges(style.alignment)))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fillPath()
        return context.makeImage()
    }

    /// Top-left origin in points, as Beautify draws.
    private static func flippedContext(width: Int, height: Int, scale: CGFloat, space: CGColorSpace) -> CGContext? {
        guard let context = AnnotationRenderer.makeContext(width: width, height: height, colorSpace: space) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        return context
    }
}
