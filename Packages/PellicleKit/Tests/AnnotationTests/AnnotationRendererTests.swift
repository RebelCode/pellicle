import CoreGraphics
import Foundation
import Testing
@testable import Annotation

private let red = RGBAColor(red: 1, green: 0, blue: 0)
private let blue = RGBAColor(red: 0, green: 0, blue: 1)
private let yellow = RGBAColor(red: 1, green: 1, blue: 0)

struct AnnotationRendererTests {
    @Test func emptyDocumentReturnsBaseImage() throws {
        let base = try Canvas.solid(width: 40, height: 20, gray: 255)
        let output = try render(AnnotationDocument(image: base, scale: 1), base)
        #expect(output.width == 40 && output.height == 20)
        #expect(try Canvas.pixel(output, 10, 10) == [255, 255, 255, 255])
    }

    @Test func filledRectangleCoversItsArea() throws {
        let base = try Canvas.solid(width: 200, height: 100, gray: 255)
        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [AnnotationItem(kind: .rectangle, start: CGPoint(x: 20, y: 10), end: CGPoint(x: 80, y: 60), color: red, filled: true)]
        let output = try render(document, base)
        #expect(try Canvas.isClose(Canvas.pixel(output, 50, 35), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 150, 80), [255, 255, 255]))
    }

    @Test func outlinedRectangleLeavesTheInsideAlone() throws {
        let base = try Canvas.solid(width: 200, height: 100, gray: 255)
        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [AnnotationItem(kind: .rectangle, start: CGPoint(x: 20, y: 10), end: CGPoint(x: 120, y: 90), color: blue, lineWidth: 6)]
        let output = try render(document, base)
        #expect(try Canvas.isClose(Canvas.pixel(output, 70, 50), [255, 255, 255]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 20, 50), [0, 0, 255]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 70, 10), [0, 0, 255]))
    }

    @Test func ellipseFillsTheCentreButNotTheCorners() throws {
        let base = try Canvas.solid(width: 200, height: 100, gray: 255)
        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [AnnotationItem(kind: .ellipse, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 200, y: 100), color: red, filled: true)]
        let output = try render(document, base)
        #expect(try Canvas.isClose(Canvas.pixel(output, 100, 50), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 3, 3), [255, 255, 255], tolerance: 40))
    }

    @Test func lineIsDrawnBetweenItsEnds() throws {
        let base = try Canvas.solid(width: 200, height: 100, gray: 255)
        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [AnnotationItem(kind: .line, start: CGPoint(x: 20, y: 50), end: CGPoint(x: 180, y: 50), color: blue, lineWidth: 8)]
        let output = try render(document, base)
        #expect(try Canvas.isClose(Canvas.pixel(output, 100, 50), [0, 0, 255]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 100, 20), [255, 255, 255]))
    }

    @Test func arrowHasAWideHeadAndAFineTail() throws {
        let base = try Canvas.solid(width: 300, height: 120, gray: 255)
        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [AnnotationItem(kind: .arrow, start: CGPoint(x: 20, y: 60), end: CGPoint(x: 280, y: 60), color: red, lineWidth: 6)]
        let output = try render(document, base)
        #expect(try Canvas.isClose(Canvas.pixel(output, 270, 60), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 150, 60), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 255, 70), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 40, 70), [255, 255, 255], tolerance: 40))
        #expect(try Canvas.isClose(Canvas.pixel(output, 150, 100), [255, 255, 255]))
    }

    @Test func highlighterMultipliesSoDarkPixelsStayDark() throws {
        let base = try Canvas.halves(width: 200, height: 100)
        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [AnnotationItem(kind: .highlighter, points: [CGPoint(x: 10, y: 50), CGPoint(x: 100, y: 50), CGPoint(x: 190, y: 50)], color: yellow, lineWidth: 4)]
        let output = try render(document, base)
        let onWhite = try Canvas.pixel(output, 50, 50)
        #expect(onWhite[0] > 230 && onWhite[1] > 230 && onWhite[2] < 120)
        #expect(try Canvas.isClose(Canvas.pixel(output, 150, 50), [0, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 50, 90), [255, 255, 255]))
    }

    @Test func penFollowsItsPoints() throws {
        let base = try Canvas.solid(width: 200, height: 100, gray: 255)
        var document = AnnotationDocument(image: base, scale: 1)
        let points = stride(from: 10.0, through: 190.0, by: 10).map { CGPoint(x: $0, y: 30) }
        document.items = [AnnotationItem(kind: .pen, points: points, color: blue, lineWidth: 6)]
        let output = try render(document, base)
        #expect(try Canvas.isClose(Canvas.pixel(output, 95, 30), [0, 0, 255]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 95, 70), [255, 255, 255]))
    }

    @Test func countersAreNumberedInOrder() throws {
        let base = try Canvas.solid(width: 200, height: 100, gray: 255)
        var document = AnnotationDocument(image: base, scale: 1)
        let first = AnnotationItem(kind: .counter, start: CGPoint(x: 40, y: 50), color: red)
        let line = AnnotationItem(kind: .line, start: .zero, end: CGPoint(x: 1, y: 1))
        let second = AnnotationItem(kind: .counter, start: CGPoint(x: 140, y: 50), color: red)
        document.items = [first, line, second]
        #expect(document.counterNumber(of: first) == 1)
        #expect(document.counterNumber(of: second) == 2)
        let output = try render(document, base)
        let radius = AnnotationRenderer.counterRadius(of: first)
        #expect(try Canvas.isClose(Canvas.pixel(output, 40 + Int(radius * 0.7), 50), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 40, 50 - Int(radius * 0.75)), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 90, 50), [255, 255, 255]))
    }

    @Test func textWithBackgroundDrawsAPill() throws {
        let base = try Canvas.solid(width: 300, height: 100, gray: 255)
        var document = AnnotationDocument(image: base, scale: 1)
        let item = AnnotationItem(kind: .text, start: CGPoint(x: 10, y: 10), color: blue, text: "Hello", fontSize: 30, textBackground: true)
        document.items = [item]
        let box = AnnotationRenderer.textBounds(of: item)
        #expect(box.width > 60 && box.height > 30)
        let output = try render(document, base)
        #expect(try Canvas.isClose(Canvas.pixel(output, Int(box.minX) + 6, Int(box.midY)), [0, 0, 255]))
        #expect(try Canvas.isClose(Canvas.pixel(output, Int(box.maxX) + 20, Int(box.midY)), [255, 255, 255]))
    }

    @Test func plainTextUsesTheItemColour() throws {
        let base = try Canvas.solid(width: 300, height: 100, gray: 255)
        var document = AnnotationDocument(image: base, scale: 1)
        let item = AnnotationItem(kind: .text, start: CGPoint(x: 10, y: 10), color: red, text: "IIIII", fontSize: 40)
        document.items = [item]
        let output = try render(document, base)
        let box = AnnotationRenderer.textBounds(of: item)
        var redPixels = 0
        for x in Int(box.minX)..<Int(box.maxX) {
            let pixel = try Canvas.pixel(output, x, Int(box.midY))
            if pixel[0] > 200 && pixel[1] < 60 && pixel[2] < 60 { redPixels += 1 }
        }
        #expect(redPixels > 10)
    }

    @Test func pixelateMakesUniformBlocks() throws {
        let base = try Canvas.stripes(width: 200, height: 100)
        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [AnnotationItem(kind: .pixelate, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 100), lineWidth: 4)]
        let output = try render(document, base)
        let a = try Canvas.pixel(output, 2, 2)
        let b = try Canvas.pixel(output, 3, 2)
        #expect(Canvas.isClose(a, Array(b.prefix(3)), tolerance: 2))
        #expect(a[0] > 40 && a[0] < 215)
        let untouched = try Canvas.pixel(output, 150, 50)
        #expect(untouched[0] == 0 || untouched[0] == 255)
    }

    @Test func blurSoftensSharpEdges() throws {
        let base = try Canvas.halves(width: 200, height: 100)
        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [AnnotationItem(kind: .blur, start: CGPoint(x: 60, y: 0), end: CGPoint(x: 140, y: 100))]
        let output = try render(document, base)
        let edge = try Canvas.pixel(output, 101, 50)
        #expect(edge[0] > 30 && edge[0] < 225)
        #expect(try Canvas.isClose(Canvas.pixel(output, 20, 50), [255, 255, 255]))
    }

    @Test func spotlightDimsOutsideItsRect() throws {
        let base = try Canvas.solid(width: 200, height: 100, gray: 255)
        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [
            AnnotationItem(kind: .spotlight, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 80, y: 80)),
            AnnotationItem(kind: .spotlight, start: CGPoint(x: 60, y: 20), end: CGPoint(x: 120, y: 80)),
        ]
        let output = try render(document, base)
        #expect(try Canvas.isClose(Canvas.pixel(output, 50, 50), [255, 255, 255]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 70, 50), [255, 255, 255]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 160, 50), [115, 115, 115], tolerance: 6))
    }

    @Test func cropKeepsOnlyTheVisibleRect() throws {
        let base = try Canvas.halves(width: 200, height: 100)
        var document = AnnotationDocument(image: base, scale: 1)
        document.crop = CGRect(x: 90, y: 10, width: 40, height: 30)
        let output = try render(document, base)
        #expect(output.width == 40 && output.height == 30)
        #expect(try Canvas.isClose(Canvas.pixel(output, 5, 5), [255, 255, 255]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 30, 5), [0, 0, 0]))
    }

    @Test func retinaDocumentsRenderAtPixelScale() throws {
        let base = try Canvas.solid(width: 400, height: 200, gray: 255)
        var document = AnnotationDocument(image: base, scale: 2)
        #expect(document.size == CGSize(width: 200, height: 100))
        document.items = [AnnotationItem(kind: .rectangle, start: CGPoint(x: 100, y: 0), end: CGPoint(x: 200, y: 100), color: red, filled: true)]
        document.crop = CGRect(x: 50, y: 0, width: 100, height: 50)
        let output = try render(document, base)
        #expect(output.width == 200 && output.height == 100)
        #expect(try Canvas.isClose(Canvas.pixel(output, 50, 50), [255, 255, 255]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 150, 50), [255, 0, 0]))
    }

    @Test func beautifyAddsPaddingBackgroundAndRoundedCorners() throws {
        let base = try Canvas.solid(width: 100, height: 50, gray: 0)
        var document = AnnotationDocument(image: base, scale: 1)
        document.style = BeautifyStyle(enabled: true, padding: 20, background: .solid(blue), cornerRadius: 12, shadow: false)
        let output = try render(document, base)
        #expect(output.width == 140 && output.height == 90)
        #expect(try Canvas.isClose(Canvas.pixel(output, 5, 5), [0, 0, 255]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 70, 45), [0, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 21, 21), [0, 0, 255], tolerance: 30))
    }

    @Test func beautifyAspectPresetsSetTheOutputRatio() throws {
        let base = try Canvas.solid(width: 100, height: 100, gray: 0)
        var document = AnnotationDocument(image: base, scale: 1)
        document.style = BeautifyStyle(enabled: true, padding: 10, background: .solid(red), cornerRadius: 0, shadow: true, aspect: .wide)
        let output = try render(document, base)
        #expect(output.height == 120)
        #expect(abs(Double(output.width) / Double(output.height) - 16.0 / 9.0) < 0.02)
        let layout = AnnotationRenderer.layout(for: document)
        #expect(abs(layout.imageRect.midX - layout.canvasSize.width / 2) < 1)
    }

    @Test func beautifyWithoutBackgroundIsTransparentAroundTheImage() throws {
        let base = try Canvas.solid(width: 60, height: 60, gray: 0)
        var document = AnnotationDocument(image: base, scale: 2)
        document.style = BeautifyStyle(enabled: true, padding: 10, background: .none, cornerRadius: 0, shadow: false)
        let output = try render(document, base)
        #expect(output.width == 100 && output.height == 100)
        #expect(try Canvas.pixel(output, 2, 2)[3] == 0)
        #expect(try Canvas.pixel(output, 50, 50) == [0, 0, 0, 255])
    }

    @Test func documentRoundTripsThroughJSON() throws {
        var document = AnnotationDocument(size: CGSize(width: 320, height: 200), scale: 2, baseImageURL: URL(fileURLWithPath: "/tmp/a.png"))
        document.items = AnnotationItem.Kind.allCases.map { AnnotationItem(kind: $0, start: CGPoint(x: 1, y: 2), end: CGPoint(x: 30, y: 40), points: [CGPoint(x: 3, y: 4)], text: "Hi") }
        document.crop = CGRect(x: 10, y: 10, width: 100, height: 80)
        document.style = BeautifyStyle(enabled: true, background: BeautifyStyle.gradients[2], aspect: .square)
        let decoded = try JSONDecoder().decode(AnnotationDocument.self, from: document.json())
        #expect(decoded == document)
    }

    @Test func boundsCoverEachKind() {
        let arrow = AnnotationItem(kind: .arrow, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 110, y: 10), lineWidth: 4)
        #expect(AnnotationRenderer.bounds(of: arrow).contains(CGPoint(x: 100, y: 18)))
        let pen = AnnotationItem(kind: .pen, points: [CGPoint(x: 5, y: 5), CGPoint(x: 50, y: 40)], lineWidth: 4)
        #expect(AnnotationRenderer.bounds(of: pen) == CGRect(x: 3, y: 3, width: 49, height: 39))
        let counter = AnnotationItem(kind: .counter, start: CGPoint(x: 50, y: 50), lineWidth: 4)
        #expect(AnnotationRenderer.bounds(of: counter).width == AnnotationRenderer.counterRadius(of: counter) * 2)
    }

    private func render(_ document: AnnotationDocument, _ base: CGImage) throws -> CGImage {
        try #require(AnnotationRenderer.render(document, baseImage: base))
    }
}

enum Canvas {
    static func solid(width: Int, height: Int, gray: UInt8) throws -> CGImage {
        try make(width: width, height: height) { _, _ in gray }
    }

    /// White on the left half, black on the right.
    static func halves(width: Int, height: Int) throws -> CGImage {
        try make(width: width, height: height) { x, _ in x < width / 2 ? 255 : 0 }
    }

    /// One-pixel black and white vertical stripes.
    static func stripes(width: Int, height: Int) throws -> CGImage {
        try make(width: width, height: height) { x, _ in x % 2 == 0 ? 255 : 0 }
    }

    private static func make(width: Int, height: Int, gray: (Int, Int) -> UInt8) throws -> CGImage {
        var bytes = [UInt8]()
        bytes.reserveCapacity(width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let value = gray(x, y)
                bytes += [value, value, value, 255]
            }
        }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        return try #require(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }

    /// RGBA of the pixel at x, y counted from the top-left.
    static func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return pixel
    }

    static func isClose(_ pixel: [UInt8], _ rgb: [Int], tolerance: Int = 12) -> Bool {
        zip(pixel.prefix(3), rgb).allSatisfy { abs(Int($0) - $1) <= tolerance }
    }

    static func isClose(_ pixel: [UInt8], _ rgb: [UInt8], tolerance: Int = 12) -> Bool {
        isClose(pixel, rgb.map(Int.init), tolerance: tolerance)
    }
}
