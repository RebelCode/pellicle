import CoreGraphics
import Foundation
import Testing
@testable import Annotation

private let indigo = RGBAColor(hex: 0x5B5BE6)
private let sunflower = RGBAColor(hex: 0xFFCE2E)

struct TextPresetTests {
    @Test func thereAreSevenTextStyles() {
        #expect(AnnotationItem.TextStyle.allCases.count == 7)
        #expect(AnnotationItem.TextStyle.allCases.filter(\.hasPlate) == [.pill, .marker, .boxed, .caption])
    }

    @Test func markerTintsTheBoxCornerAndInksTheLetters() throws {
        let base = try Canvas.solid(width: 300, height: 120, gray: 255)
        let output = try render(text(.marker, color: sunflower), on: base)
        let box = AnnotationRenderer.textBounds(of: text(.marker, color: sunflower))
        // Just inside the box's left edge, away from the letters: the yellow at 45% over white.
        let tint = try Canvas.pixel(output, Int(box.minX) + 3, Int(box.midY))
        #expect(Canvas.isClose(tint, [255, 233, 161], tolerance: 8))
        #expect(AnnotationRenderer.textInkColor(of: text(.marker, color: sunflower)).luminance < 0.15)
    }

    @Test func boxedDrawsAColouredRimAroundALightPlate() throws {
        let base = try Canvas.solid(width: 300, height: 120, gray: 128)
        let item = text(.boxed, color: indigo)
        let output = try render(item, on: base)
        let box = AnnotationRenderer.textBounds(of: item)
        let rim = try Canvas.pixel(output, Int(box.midX), Int(box.minY) + 1)
        let inside = try Canvas.pixel(output, Int(box.minX) + 5, Int(box.midY))
        #expect(Canvas.isClose(rim, [0x5B, 0x5B, 0xE6], tolerance: 30))
        #expect(Canvas.isClose(inside, [255, 255, 255], tolerance: 6))
    }

    @Test func captionSitsOnADarkPlateAndTurnsDarkInkWhite() throws {
        let base = try Canvas.solid(width: 300, height: 120, gray: 255)
        let item = text(.caption, color: indigo)
        let output = try render(item, on: base)
        let box = AnnotationRenderer.textBounds(of: item)
        let plate = try Canvas.pixel(output, Int(box.minX) + 5, Int(box.midY))
        #expect(plate[0] < 70 && plate[1] < 70 && plate[2] < 70)
        #expect(AnnotationRenderer.textInkColor(of: text(.caption, color: RGBAColor(hex: 0x1D1F24))) == .white)
        #expect(AnnotationRenderer.textInkColor(of: text(.caption, color: sunflower)) == sunflower)
    }

    @Test func plainStylesHaveNoPlateRadius() {
        for style in AnnotationItem.TextStyle.allCases {
            let item = text(style, color: indigo)
            let radius = AnnotationRenderer.plateRadius(of: item, box: AnnotationRenderer.textBounds(of: item))
            #expect((radius > 0) == style.hasPlate, "\(style)")
        }
    }

    private func text(_ style: AnnotationItem.TextStyle, color: RGBAColor) -> AnnotationItem {
        AnnotationItem(kind: .text, start: CGPoint(x: 20, y: 30), color: color, text: "Hi", fontSize: 32, textStyle: style)
    }

    private func render(_ item: AnnotationItem, on base: CGImage) throws -> CGImage {
        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [item]
        return try #require(AnnotationRenderer.render(document, baseImage: base))
    }
}

struct SecureFilterTests {
    private let area = (start: CGPoint(x: 20, y: 20), end: CGPoint(x: 180, y: 100))

    @Test func olderItemsDecodeAsSmoothWithNoBand() throws {
        let json = #"{"kind":"pixelate","start":[0,0],"end":[10,10]}"#
        let item = try JSONDecoder().decode(AnnotationItem.self, from: Data(json.utf8))
        #expect(item.filterMode == .smooth && item.bandHeight == nil)
        let unknown = #"{"kind":"blur","filterMode":"quantum"}"#
        #expect(try JSONDecoder().decode(AnnotationItem.self, from: Data(unknown.utf8)).filterMode == .smooth)
    }

    @Test func modeAndBandRoundTrip() throws {
        let item = AnnotationItem(kind: .highlighter, filterMode: .secure, bandHeight: 17)
        let decoded = try JSONDecoder().decode(AnnotationItem.self, from: JSONEncoder().encode(item))
        #expect(decoded.filterMode == .secure && decoded.bandHeight == 17)
    }

    @Test func secureOutputIgnoresTheSourceBeyondItsMeanColour() throws {
        // Very different images with the same mean over the box: black and white halves, and fine stripes.
        let halves = try Canvas.halves(width: 200, height: 120)
        let stripes = try Canvas.stripes(width: 200, height: 120)
        for kind in [AnnotationItem.Kind.pixelate, .blur] {
            let a = try render(kind, .secure, seed: 42, on: halves)
            let b = try render(kind, .secure, seed: 42, on: stripes)
            #expect(try crop(a) == crop(b), "\(kind)")
            // The smooth filter does give the sources away.
            #expect(try crop(render(kind, .smooth, seed: 42, on: halves)) != crop(render(kind, .smooth, seed: 42, on: stripes)), "\(kind)")
        }
    }

    @Test func secureIsStablePerSeedAndChangesWithIt() throws {
        let base = try Canvas.make(width: 200, height: 120) { x, y in UInt8(60 + (x + y) / 3) }
        let first = try render(.pixelate, .secure, seed: 7, on: base)
        #expect(try Canvas.bytes(first) == Canvas.bytes(render(.pixelate, .secure, seed: 7, on: base)))
        #expect(try crop(first) != crop(render(.pixelate, .secure, seed: 8, on: base)))
        #expect(try changedFraction(first, render(.pixelate, .smooth, seed: 7, on: base), in: CGRect(x: 20, y: 20, width: 160, height: 80)) > 0.5)
        // Outside the box nothing moves.
        #expect(try Canvas.pixel(first, 5, 5) == Canvas.pixel(base, 5, 5))
        #expect(try Canvas.pixel(first, 195, 115) == Canvas.pixel(base, 195, 115))
    }

    @Test func seedsAreRandomAndSaved() throws {
        let seeds = Set((0..<16).map { _ in AnnotationItem.makeNoiseSeed() })
        #expect(seeds.count > 12)
        let item = AnnotationItem(kind: .pixelate, filterMode: .secure, noiseSeed: 0xFFFF_FFFE)
        #expect(try JSONDecoder().decode(AnnotationItem.self, from: JSONEncoder().encode(item)).noiseSeed == 0xFFFF_FFFE)
    }

    @Test func secureBlurStaysInsideItsBox() throws {
        let base = try Canvas.stripes(width: 200, height: 120)
        let secure = try render(.blur, .secure, seed: 3, on: base)
        #expect(try Canvas.pixel(secure, 190, 110) == Canvas.pixel(base, 190, 110))
        let middle = try Canvas.pixel(secure, 100, 60)
        #expect(middle[0] > 60 && middle[0] < 200)
    }

    private func crop(_ image: CGImage) throws -> [UInt8] {
        try Canvas.bytes(try #require(image.cropping(to: CGRect(x: area.start.x, y: area.start.y, width: area.end.x - area.start.x, height: area.end.y - area.start.y))))
    }

    private func render(_ kind: AnnotationItem.Kind, _ mode: AnnotationItem.FilterMode, seed: UInt32, on base: CGImage) throws -> CGImage {
        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [AnnotationItem(kind: kind, start: area.start, end: area.end, filterMode: mode, noiseSeed: seed)]
        return try #require(AnnotationRenderer.render(document, baseImage: base))
    }

    private func changedFraction(_ a: CGImage, _ b: CGImage, in rect: CGRect) throws -> Double {
        let left = try Canvas.bytes(a), right = try Canvas.bytes(b)
        var changed = 0, total = 0
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) {
                let offset = (y * a.width + x) * 4
                total += 1
                if (0..<3).contains(where: { abs(Int(left[offset + $0]) - Int(right[offset + $0])) > 2 }) { changed += 1 }
            }
        }
        return Double(changed) / Double(max(total, 1))
    }
}

struct ImageResizeTests {
    private let base = CGSize(width: 1600, height: 1000)

    @Test func typedWidthKeepsTheAspect() {
        let scale = ImageResize.scale(width: 800, base: base, current: CGSize(width: 1, height: 1), keepsAspect: true)
        #expect(scale == CGSize(width: 0.5, height: 0.5))
        #expect(ImageResize.pixels(base: base, scale: scale) == CGSize(width: 800, height: 500))
    }

    @Test func typedSidesCanBeSetApart() {
        var scale = ImageResize.scale(width: 800, base: base, current: CGSize(width: 1, height: 1), keepsAspect: false)
        scale = ImageResize.scale(height: 250, base: base, current: scale, keepsAspect: false)
        #expect(ImageResize.pixels(base: base, scale: scale) == CGSize(width: 800, height: 250))
        #expect(ImageResize.percent(of: scale) == nil)
    }

    @Test func limitsAndPresets() {
        let tiny = ImageResize.scale(width: 1, base: base, current: CGSize(width: 1, height: 1), keepsAspect: true)
        #expect(tiny.width == ImageResize.scaleRange.lowerBound)
        let huge = ImageResize.scale(width: 1_000_000, base: base, current: CGSize(width: 1, height: 1), keepsAspect: true)
        #expect(ImageResize.pixels(base: base, scale: huge).width <= ImageResize.maxSide)
        #expect(ImageResize.percent(of: ImageResize.scale(percent: 75)) == 75)
        #expect(ImageResize.standardResolution(pixelsPerPoint: 2) == CGSize(width: 0.5, height: 0.5))
        #expect(ImageResize.pixels(base: CGSize(width: 3, height: 3), scale: CGSize(width: 0.05, height: 0.05)) == CGSize(width: 1, height: 1))
    }

    @Test func renderComesOutAtTheResizedSize() throws {
        let image = try Canvas.solid(width: 400, height: 200, gray: 200)
        var document = AnnotationDocument(image: image, scale: 2)
        document.outputScale = CGSize(width: 0.5, height: 0.5)
        let output = try #require(AnnotationRenderer.render(document, baseImage: image))
        #expect(output.width == 200 && output.height == 100)
        #expect(AnnotationRenderer.outputPixelSize(for: document) == CGSize(width: 200, height: 100))
        #expect(document.exportScale == 1)
        #expect(!document.isPlain)
        document.outputScale = CGSize(width: 2, height: 2)
        #expect(document.exportScale == 2)
        document.outputScale = CGSize(width: 1, height: 1)
        #expect(document.isPlain && document.exportScale == 2)
    }

    @Test func resizeIsSavedAndSanitized() throws {
        var document = AnnotationDocument(size: CGSize(width: 100, height: 50))
        document.outputScale = CGSize(width: 0.3, height: 0.3)
        let decoded = try JSONDecoder().decode(AnnotationDocument.self, from: document.json())
        #expect(decoded.outputScale == CGSize(width: 0.3, height: 0.3))
        let old = try JSONDecoder().decode(AnnotationDocument.self, from: Data(#"{"size":[100,50]}"#.utf8))
        #expect(old.isNativeSize)
        document.outputScale = CGSize(width: CGFloat.nan, height: 900)
        #expect(document.sanitized().outputScale == CGSize(width: 1, height: 8))
    }
}

struct TextLineFitTests {
    private let lines = [CGRect(x: 40, y: 100, width: 300, height: 18), CGRect(x: 40, y: 130, width: 220, height: 18)]

    @Test func levelStrokeTakesTheLineUnderIt() throws {
        let fit = try #require(TextLineFit.fit([CGPoint(x: 50, y: 112), CGPoint(x: 330, y: 112)], width: 18, lines: lines))
        #expect(fit.points.allSatisfy { $0.y == 109 })
        #expect(abs(fit.height - 18 * TextLineFit.padding) < 0.001)
        // Ends near the line's edges land on them.
        #expect(fit.points.map(\.x) == [40, 340])
    }

    @Test func picksTheNearerOfTwoLines() throws {
        let fit = try #require(TextLineFit.fit([CGPoint(x: 70, y: 135), CGPoint(x: 200, y: 135)], width: 18, lines: lines))
        #expect(fit.points[0].y == 139)
        #expect(fit.points.map(\.x) == [70, 200])
    }

    @Test func rightToLeftStrokesKeepTheirDirection() throws {
        let fit = try #require(TextLineFit.fit([CGPoint(x: 330, y: 110), CGPoint(x: 45, y: 110)], width: 18, lines: lines))
        #expect(fit.points.map(\.x) == [340, 40])
    }

    @Test func noFitAwayFromTextOrOnASlope() {
        #expect(TextLineFit.fit([CGPoint(x: 50, y: 300), CGPoint(x: 330, y: 300)], width: 18, lines: lines) == nil)
        #expect(TextLineFit.fit([CGPoint(x: 50, y: 100), CGPoint(x: 330, y: 160)], width: 18, lines: lines) == nil)
        #expect(TextLineFit.fit([CGPoint(x: 400, y: 110), CGPoint(x: 600, y: 110)], width: 18, lines: lines) == nil)
        #expect(TextLineFit.fit([CGPoint(x: 50, y: 110)], width: 18, lines: lines) == nil)
    }
}

struct ImageEdgesTests {
    @Test func findsThePanelBorderAndNotTheSpeckles() throws {
        // A white image with a grey panel from x 60 to 140 and y 30 to 90, and a few dark dots.
        let image = try Canvas.make(width: 200, height: 120) { x, y in
            if (x == 20 || x == 21) && (y == 10 || y == 11) { return 0 }
            return (60..<140).contains(x) && (30..<90).contains(y) ? 120 : 255
        }
        let edges = ImageEdges.detect(in: image)
        #expect(edges.vertical == [60, 140])
        #expect(edges.horizontal == [30, 90])
        #expect(edges.inPoints(scale: 2).vertical == [30, 70])
    }

    @Test func flatImageHasNoEdges() throws {
        #expect(ImageEdges.detect(in: try Canvas.solid(width: 100, height: 100, gray: 40)) == ImageEdges())
    }

    @Test func snapsToTheNearestGuideInReach() {
        #expect(EdgeSnap.nearest(103, in: [100, 105, 140], within: 4) == 105)
        #expect(EdgeSnap.nearest(120, in: [100, 140], within: 4) == nil)
        let shift = EdgeSnap.shift(low: 98, high: 147, guides: [100, 150], within: 5)
        #expect(shift?.offset == 2 && shift?.guide == 100)
        #expect(EdgeSnap.shift(low: 10, high: 20, guides: [50], within: 5) == nil)
    }
}
