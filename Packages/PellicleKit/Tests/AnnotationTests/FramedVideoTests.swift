import CoreGraphics
import CoreImage
import Testing
@testable import Annotation

@Suite struct FramedVideoTests {
    private let blue = BeautifyStyle.Background.solid(RGBAColor(red: 0, green: 0, blue: 1))
    private let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100))

    private func style(padding: CGFloat = 40, radius: CGFloat = 20, aspect: BeautifyStyle.Aspect = .auto, shadow: Bool = false) -> BeautifyStyle {
        BeautifyStyle(enabled: true, padding: padding, background: blue, cornerRadius: radius, shadow: shadow, aspect: aspect)
    }

    /// RGBA bytes with row 0 at the top.
    private func pixels(_ image: CIImage) -> (width: Int, height: Int, bytes: [UInt8]) {
        let width = Int(image.extent.width)
        let height = Int(image.extent.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
        let flipped = image.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -image.extent.height))
        context.render(flipped, toBitmap: &bytes, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return (width, height, bytes)
    }

    private func pixel(_ data: (width: Int, height: Int, bytes: [UInt8]), _ x: Int, _ y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        let index = (y * data.width + x) * 4
        return (data.bytes[index], data.bytes[index + 1], data.bytes[index + 2])
    }

    private func isRed(_ p: (r: UInt8, g: UInt8, b: UInt8)) -> Bool { p.r > 200 && p.g < 50 && p.b < 50 }
    private func isBlue(_ p: (r: UInt8, g: UInt8, b: UInt8)) -> Bool { p.b > 200 && p.r < 50 && p.g < 50 }

    @Test func canvasAddsPaddingOnEachSide() {
        #expect(FramedVideo.canvasSize(contentSize: CGSize(width: 1000, height: 600), style: style(padding: 50)) == CGSize(width: 1100, height: 700))
    }

    @Test func canvasSidesAreEven() {
        let size = FramedVideo.canvasSize(contentSize: CGSize(width: 641, height: 399), style: style(padding: 10))
        #expect(size == CGSize(width: 662, height: 420))
    }

    @Test func aspectPresetsShapeTheCanvas() {
        let content = CGSize(width: 1440, height: 900)
        for (aspect, ratio) in [(BeautifyStyle.Aspect.wide, 16.0 / 9.0), (.standard, 4.0 / 3.0), (.square, 1), (.story, 9.0 / 16.0)] {
            let size = FramedVideo.canvasSize(contentSize: content, style: style(aspect: aspect))
            #expect(abs(size.width / size.height - ratio) < 0.005, "\(aspect.title) came out \(size)")
            #expect(size.width >= content.width + 80 && size.height >= content.height + 80, "\(aspect.title) cropped the recording")
            #expect(Int(size.width) % 2 == 0 && Int(size.height) % 2 == 0)
        }
    }

    @Test func styleSwitchedOffStillFrames() {
        var off = style(padding: 30)
        off.enabled = false
        #expect(FramedVideo.canvasSize(contentSize: CGSize(width: 100, height: 100), style: off) == CGSize(width: 160, height: 160))
    }

    @Test func frameFillsTheOpeningOverTheBackground() throws {
        let framed = try #require(FramedVideo(style: style(), contentSize: CGSize(width: 200, height: 100), edgeColor: nil))
        let out = framed.compose(red)
        #expect(out.extent == CGRect(x: 0, y: 0, width: 280, height: 180))
        let data = pixels(out)
        #expect(isBlue(pixel(data, 4, 4)), "padding shows the background")
        #expect(isBlue(pixel(data, 275, 175)))
        #expect(isRed(pixel(data, 140, 90)), "the recording fills the middle")
        #expect(isRed(pixel(data, 41, 90)) && isRed(pixel(data, 238, 90)), "edges stay solid up to the opening")
        #expect(isRed(pixel(data, 140, 41)) && isRed(pixel(data, 140, 138)))
        #expect(isBlue(pixel(data, 38, 90)) && isBlue(pixel(data, 241, 90)), "nothing spills past the opening")
        #expect(isBlue(pixel(data, 42, 42)), "rounded corners cut the recording")
    }

    @Test func squareCornersWhenRadiusIsZero() throws {
        let framed = try #require(FramedVideo(style: style(radius: 0), contentSize: CGSize(width: 200, height: 100), edgeColor: nil))
        #expect(isRed(pixel(pixels(framed.compose(red)), 41, 41)))
    }

    @Test func smallerOutputScalesEverything() throws {
        let framed = try #require(FramedVideo(style: style(), contentSize: CGSize(width: 200, height: 100), outputSize: CGSize(width: 140, height: 90), edgeColor: nil))
        let out = framed.compose(red)
        #expect(out.extent.size == CGSize(width: 140, height: 90))
        let data = pixels(out)
        #expect(isBlue(pixel(data, 10, 45)) && isRed(pixel(data, 70, 45)) && isRed(pixel(data, 22, 45)))
    }

    @Test func frameOfAnyExtentIsScaledIn() throws {
        let framed = try #require(FramedVideo(style: style(), contentSize: CGSize(width: 200, height: 100), edgeColor: nil))
        let offset = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 30, y: 50, width: 400, height: 200))
        let data = pixels(framed.compose(offset))
        #expect(isRed(pixel(data, 41, 90)) && isRed(pixel(data, 238, 90)) && isBlue(pixel(data, 4, 4)))
    }

    @Test func leadingAlignmentSitsFlushWithSquareCorners() throws {
        var leading = style(aspect: .wide)
        leading.alignment = .leading
        let framed = try #require(FramedVideo(style: leading, contentSize: CGSize(width: 200, height: 100), edgeColor: nil))
        let data = pixels(framed.compose(red))
        let middle = data.height / 2
        let top = (data.height - 180) / 2 + 41
        #expect(isRed(pixel(data, 0, middle)), "flush against the left edge")
        #expect(isBlue(pixel(data, data.width - 2, middle)), "the free space is on the right")
        #expect(isRed(pixel(data, 1, top)), "flush corners stay square")
    }

    @Test func balancedBackgroundUsesTheEdgeColour() throws {
        var balanced = style()
        balanced.background = .balanced
        let green = RGBAColor(red: 0, green: 1, blue: 0)
        let framed = try #require(FramedVideo(style: balanced, contentSize: CGSize(width: 200, height: 100), edgeColor: green))
        let p = pixel(pixels(framed.compose(red)), 4, 4)
        #expect(p.g > 200 && p.r < 50 && p.b < 50)
    }

    @Test func shadowDarkensThePaddingBelowTheFrame() throws {
        let light = BeautifyStyle(enabled: true, padding: 40, background: .solid(RGBAColor(red: 1, green: 1, blue: 1)), cornerRadius: 12, shadow: true)
        let framed = try #require(FramedVideo(style: light, contentSize: CGSize(width: 200, height: 100), edgeColor: nil))
        let data = pixels(framed.compose(red))
        #expect(pixel(data, 140, 146).r < 245, "shadow under the frame")
        #expect(pixel(data, 2, 2).r > 245, "corners of the canvas stay clear")
    }

    @Test func emptySizesAreRejected() {
        #expect(FramedVideo(style: style(), contentSize: .zero, edgeColor: nil) == nil)
        #expect(FramedVideo(style: style(), contentSize: CGSize(width: 10, height: 10), outputSize: CGSize(width: 0, height: 10), edgeColor: nil) == nil)
    }

    @Test func documentLayoutIsUnchanged() {
        var document = AnnotationDocument(size: CGSize(width: 300, height: 200), scale: 2)
        document.style = style(padding: 24, aspect: .wide)
        #expect(AnnotationRenderer.layout(for: document) == AnnotationRenderer.layout(contentSize: CGSize(width: 300, height: 200), style: document.style, scale: 2))
    }
}
