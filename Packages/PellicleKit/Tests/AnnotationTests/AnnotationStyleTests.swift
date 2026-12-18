import CoreGraphics
import Foundation
import Testing
@testable import Annotation

private let red = RGBAColor(red: 1, green: 0, blue: 0)
private let white = RGBAColor.white

struct AnnotationStyleTests {
    // MARK: Arrows

    @Test func filledArrowHasAnEvenShaftAndASolidHead() throws {
        let base = try Canvas.solid(width: 300, height: 120, gray: 255)
        let output = try render(arrow(.filled), on: base)
        #expect(try Canvas.isClose(Canvas.pixel(output, 40, 60), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 40, 68), [255, 255, 255]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 270, 60), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 262, 69), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 36, 68), [255, 255, 255]))
    }

    @Test func doubleArrowHasAHeadAtEachEnd() throws {
        let base = try Canvas.solid(width: 300, height: 120, gray: 255)
        let output = try render(arrow(.double), on: base)
        #expect(try Canvas.isClose(Canvas.pixel(output, 262, 69), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 36, 68), [255, 0, 0]))
    }

    @Test func dotArrowEndsInADotWithoutAHead() throws {
        let base = try Canvas.solid(width: 300, height: 120, gray: 255)
        let item = arrow(.dot)
        let output = try render(item, on: base)
        let radius = AnnotationRenderer.dotRadius(of: item)
        #expect(try Canvas.isClose(Canvas.pixel(output, 280, 60), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 280, 60 + Int(radius) - 2), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 262, 69), [255, 255, 255]))
    }

    @Test func curvedArrowFollowsItsControlPoint() throws {
        let base = try Canvas.solid(width: 300, height: 160, gray: 255)
        for style in AnnotationItem.ArrowStyle.allCases {
            var item = arrow(style, y: 120)
            item.control = CGPoint(x: 150, y: 20)
            let output = try render(item, on: base)
            let middle = ArrowGeometry.curveMidpoint(item)
            #expect(abs(middle.y - 70) < 0.01)
            #expect(try Canvas.isClose(Canvas.pixel(output, Int(middle.x), Int(middle.y)), [255, 0, 0]), "\(style)")
            #expect(try Canvas.isClose(Canvas.pixel(output, 150, 120), [255, 255, 255]), "\(style)")
            #expect(AnnotationRenderer.bounds(of: item).contains(middle))
        }
    }

    @Test func bendHandleRoundTripsThroughTheControlPoint() {
        var item = arrow(.standard)
        item.control = ArrowGeometry.control(through: CGPoint(x: 150, y: 20), start: item.start, end: item.end)
        let middle = ArrowGeometry.curveMidpoint(item)
        #expect(abs(middle.x - 150) < 0.001 && abs(middle.y - 20) < 0.001)
        #expect(ArrowGeometry.spine(item).count == 33)
        #expect(ArrowGeometry.spine(arrow(.standard)).count == 2)
    }

    @Test func movingAnEndKeepsTheBendInProportion() {
        let control = CGPoint(x: 50, y: -30)
        let moved = ArrowGeometry.remap(control, from: (CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)), to: (CGPoint(x: 10, y: 10), CGPoint(x: 10, y: 210)))
        #expect(abs(moved.x - 70) < 0.001 && abs(moved.y - 110) < 0.001)
        let unchanged = ArrowGeometry.remap(control, from: (.zero, CGPoint(x: 100, y: 0)), to: (.zero, CGPoint(x: 100, y: 0)))
        #expect(unchanged == control)
    }

    @Test func defaultBendSitsToTheLeftOfTheDirection() {
        let control = ArrowGeometry.defaultControl(start: CGPoint(x: 0, y: 100), end: CGPoint(x: 100, y: 100))
        #expect(control.x == 50 && control.y < 100)
    }

    @Test func offsetMovesTheControlPoint() {
        var item = arrow(.standard)
        item.control = CGPoint(x: 100, y: 10)
        item.offset(by: CGVector(dx: 5, dy: -5))
        #expect(item.control == CGPoint(x: 105, y: 5))
    }

    // MARK: Dashes

    @Test func dashesBreakTheLineAndDotsBreakItMore() throws {
        let base = try Canvas.solid(width: 300, height: 60, gray: 255)
        func transitions(_ dash: AnnotationItem.LineDash) throws -> Int {
            let item = AnnotationItem(kind: .line, start: CGPoint(x: 20, y: 30), end: CGPoint(x: 280, y: 30), color: red, lineWidth: 6, dash: dash)
            let output = try render(item, on: base)
            var count = 0
            var previous = true
            for x in 20..<280 {
                let inked = try Canvas.pixel(output, x, 30)[1] < 128
                if inked != previous { count += 1 }
                previous = inked
            }
            return count
        }
        let solid = try transitions(.solid)
        let dashed = try transitions(.dashed)
        let dotted = try transitions(.dotted)
        #expect(solid == 0)
        #expect(dashed >= 10)
        #expect(dotted > dashed)
    }

    @Test func dashedRectangleLeavesGapsInItsEdge() throws {
        let base = try Canvas.solid(width: 200, height: 120, gray: 255)
        let item = AnnotationItem(kind: .rectangle, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 180, y: 100), color: red, lineWidth: 6, dash: .dashed)
        let output = try render(item, on: base)
        var gaps = 0
        for x in 30..<170 where try Canvas.pixel(output, x, 20)[1] > 200 { gaps += 1 }
        #expect(gaps > 20)
    }

    // MARK: Boxes

    @Test func blackoutIsOpaqueWhateverTheOpacity() throws {
        let base = try Canvas.halves(width: 200, height: 100)
        let item = AnnotationItem(kind: .blackout, start: CGPoint(x: 50, y: 20), end: CGPoint(x: 150, y: 80), color: RGBAColor.black.withAlpha(0.3), cornerRadius: 10)
        let output = try render(item, on: base)
        #expect(try Canvas.pixel(output, 60, 50) == [0, 0, 0, 255])
        #expect(try Canvas.pixel(output, 140, 50) == [0, 0, 0, 255])
        #expect(try Canvas.isClose(Canvas.pixel(output, 50, 20), [255, 255, 255], tolerance: 30))
        #expect(AnnotationItem.Kind.blackout.isBox && AnnotationItem.Kind.blackout.hasCorners)
    }

    @Test func cornerRadiusRoundsRectangles() throws {
        let base = try Canvas.solid(width: 200, height: 100, gray: 255)
        let square = AnnotationItem(kind: .rectangle, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 120, y: 80), color: red, filled: true)
        var rounded = square
        rounded.cornerRadius = 20
        #expect(try Canvas.isClose(Canvas.pixel(render(square, on: base), 21, 21), [255, 0, 0]))
        #expect(try Canvas.isClose(Canvas.pixel(render(rounded, on: base), 21, 21), [255, 255, 255]))
    }

    // MARK: Text

    @Test func outlinedTextDrawsAContrastingOutline() throws {
        let base = try Canvas.solid(width: 300, height: 100, gray: 255)
        func darkPixels(_ style: AnnotationItem.TextStyle) throws -> Int {
            let item = AnnotationItem(kind: .text, start: CGPoint(x: 10, y: 10), color: white, text: "HELLO", fontSize: 40, textStyle: style)
            let output = try render(item, on: base)
            let box = AnnotationRenderer.textBounds(of: item)
            var count = 0
            for x in stride(from: Int(box.minX), to: Int(box.maxX), by: 1) where try Canvas.pixel(output, x, Int(box.midY))[0] < 60 {
                count += 1
            }
            return count
        }
        #expect(try darkPixels(.plain) == 0)
        #expect(try darkPixels(.outlined) > 8)
    }

    @Test func shadowedTextDarkensAroundTheLettersAndPlainDoesNot() throws {
        let base = try Canvas.solid(width: 300, height: 100, gray: 255)
        func touched(_ style: AnnotationItem.TextStyle) throws -> Int {
            let item = AnnotationItem(kind: .text, start: CGPoint(x: 10, y: 10), color: white, text: "HELLO", fontSize: 40, textStyle: style)
            let output = try render(item, on: base)
            let box = AnnotationRenderer.textBounds(of: item)
            var count = 0
            for x in Int(box.minX)..<Int(box.maxX) where try Canvas.pixel(output, x, Int(box.maxY) - 4)[0] < 250 { count += 1 }
            for x in Int(box.minX)..<Int(box.maxX) where try Canvas.pixel(output, x, Int(box.midY))[0] < 250 { count += 1 }
            return count
        }
        #expect(try touched(.plain) == 0)
        #expect(try touched(.shadowed) > 0)
    }

    @Test func pillStyleFillsTheBox() throws {
        let base = try Canvas.solid(width: 300, height: 100, gray: 255)
        let item = AnnotationItem(kind: .text, start: CGPoint(x: 10, y: 10), color: red, text: "Hello", fontSize: 30, textStyle: .pill)
        let output = try render(item, on: base)
        let box = AnnotationRenderer.textBounds(of: item)
        #expect(try Canvas.isClose(Canvas.pixel(output, Int(box.minX) + 6, Int(box.midY)), [255, 0, 0]))
    }

    @Test func heavierWeightsSetWiderText() {
        let widths = AnnotationItem.TextWeight.allCases.map { AnnotationRenderer.textSize("Weighty words", fontSize: 30, weight: $0).width }
        #expect(widths == widths.sorted())
        #expect(Set(widths).count == widths.count)
    }

    @Test func alignmentMovesShortLinesWithinTheBox() throws {
        let base = try Canvas.solid(width: 400, height: 160, gray: 255)
        func firstInk(_ alignment: AnnotationItem.TextAlignment) throws -> Int {
            let item = AnnotationItem(kind: .text, start: CGPoint(x: 10, y: 10), color: red, text: "I\nIIIIIIIIIIII", fontSize: 40, textStyle: .plain, textAlignment: alignment)
            let output = try render(item, on: base)
            let box = AnnotationRenderer.textBounds(of: item)
            let row = Int(box.minY + AnnotationRenderer.textInsets(fontSize: 40).height + 24)
            for x in Int(box.minX)..<Int(box.maxX) where try Canvas.pixel(output, x, row)[1] < 128 { return x }
            return -1
        }
        let left = try firstInk(.left)
        let center = try firstInk(.center)
        let right = try firstInk(.right)
        #expect(left >= 0 && left < center && center < right)
    }

    // MARK: Counters

    @Test func outlinedCounterKeepsAWhiteInside() throws {
        let base = try Canvas.solid(width: 120, height: 120, gray: 128)
        var item = AnnotationItem(kind: .counter, start: CGPoint(x: 60, y: 60), color: red, lineWidth: 4)
        let radius = AnnotationRenderer.counterRadius(of: item)
        let probe = (60 + Int(radius * 0.7), 60)
        #expect(try Canvas.isClose(Canvas.pixel(render(item, on: base), probe.0, probe.1), [255, 0, 0]))
        item.counterStyle = .outlined
        let output = try render(item, on: base)
        #expect(try Canvas.isClose(Canvas.pixel(output, probe.0, probe.1), [255, 255, 255]))
        #expect(try Canvas.isClose(Canvas.pixel(output, 60 + Int(radius) - 2, 60), [255, 0, 0]))
    }

    @Test func countersCountOnFromTheStartInTheirOwnSequence() {
        var document = AnnotationDocument(size: CGSize(width: 100, height: 100))
        let one = AnnotationItem(kind: .counter)
        let a = AnnotationItem(kind: .counter, counterFormat: .letters)
        let two = AnnotationItem(kind: .counter)
        let b = AnnotationItem(kind: .counter, counterFormat: .letters)
        document.items = [one, a, two, b]
        #expect([one, a, two, b].map(document.counterLabel(of:)) == ["1", "A", "2", "B"])
        document.counterStart = 5
        #expect([one, a, two, b].map(document.counterLabel(of:)) == ["5", "E", "6", "F"])
    }

    @Test func letterLabelsCarryLikeColumns() {
        let letters = AnnotationItem.CounterFormat.letters
        #expect([1, 26, 27, 52, 703].map(letters.label(for:)) == ["A", "Z", "AA", "AZ", "AAA"])
        #expect(AnnotationItem.CounterFormat.numbers.label(for: 12) == "12")
    }

    // MARK: Highlighter

    @Test func nearlyLevelHighlighterStrokesSnapStraight() throws {
        let wobble = stride(from: 0.0, through: 200, by: 10).map { CGPoint(x: 20 + $0, y: 50 + sin($0 / 15) * 3) }
        let snapped = try #require(HighlighterSnap.straightened(wobble, width: 18))
        #expect(snapped.count == 2)
        #expect(snapped[0].x == 20 && snapped[1].x == 220)
        #expect(snapped[0].y == snapped[1].y && abs(snapped[0].y - 50) < 2)
        let backwards = try #require(HighlighterSnap.straightened(wobble.reversed(), width: 18))
        #expect(backwards[0].x == 220)
    }

    @Test func curvyShortOrSlopedStrokesStayFreehand() {
        let wave = stride(from: 0.0, through: 200, by: 10).map { CGPoint(x: $0, y: 50 + sin($0 / 20) * 30) }
        let short = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 1)]
        let slope = stride(from: 0.0, through: 200, by: 10).map { CGPoint(x: $0, y: $0 * 0.4) }
        #expect(HighlighterSnap.straightened(wave, width: 18) == nil)
        #expect(HighlighterSnap.straightened(short, width: 18) == nil)
        #expect(HighlighterSnap.straightened(slope, width: 18) == nil)
    }

    // MARK: Recent colours

    @Test func recentColoursPutTheNewestFirstWithoutRepeats() {
        let teal = RGBAColor(hex: 0x14B8A6)
        let plum = RGBAColor(hex: 0x7E22CE)
        var list = RecentColors.adding(teal.withAlpha(0.4), to: [])
        #expect(list == [teal])
        list = RecentColors.adding(plum, to: list)
        list = RecentColors.adding(teal, to: list)
        #expect(list == [teal, plum])
        #expect(RecentColors.adding(red, to: list, excluding: [red]) == list)
        let many = (0..<20).reduce([RGBAColor]()) { RecentColors.adding(RGBAColor(hex: UInt32($1 * 4000)), to: $0) }
        #expect(many.count == 8)
    }

    // MARK: Documents

    @Test func everyOptionRoundTripsAndRendersTheSameAfterDecoding() throws {
        let base = try Canvas.halves(width: 320, height: 240)
        var document = AnnotationDocument(image: base, scale: 1)
        document.counterStart = 3
        document.items = [
            AnnotationItem(kind: .arrow, start: CGPoint(x: 20, y: 200), end: CGPoint(x: 300, y: 40), color: red, lineWidth: 5, arrowStyle: .double, control: CGPoint(x: 80, y: 40), dash: .dashed),
            AnnotationItem(kind: .arrow, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 200, y: 20), arrowStyle: .dot, dash: .dotted),
            AnnotationItem(kind: .arrow, start: CGPoint(x: 20, y: 230), end: CGPoint(x: 300, y: 220), control: CGPoint(x: 160, y: 160)),
            AnnotationItem(kind: .rectangle, start: CGPoint(x: 40, y: 60), end: CGPoint(x: 140, y: 120), cornerRadius: 14, dash: .dashed),
            AnnotationItem(kind: .ellipse, start: CGPoint(x: 160, y: 60), end: CGPoint(x: 260, y: 120), dash: .dotted),
            AnnotationItem(kind: .blackout, start: CGPoint(x: 150, y: 130), end: CGPoint(x: 220, y: 160), color: .black, cornerRadius: 4),
            AnnotationItem(kind: .text, start: CGPoint(x: 30, y: 130), color: white, text: "Outlined\nright", fontSize: 22, textStyle: .outlined, fontWeight: .heavy, textAlignment: .right),
            AnnotationItem(kind: .text, start: CGPoint(x: 200, y: 180), color: red, text: "Medium", fontSize: 18, textStyle: .plain, fontWeight: .medium, textAlignment: .center),
            AnnotationItem(kind: .counter, start: CGPoint(x: 280, y: 100), color: red, counterStyle: .outlined, counterFormat: .letters),
            AnnotationItem(kind: .counter, start: CGPoint(x: 280, y: 160), color: red),
            AnnotationItem(kind: .highlighter, points: [CGPoint(x: 30, y: 180), CGPoint(x: 200, y: 180)], color: RGBAColor(hex: 0xFFCE2E)),
        ]
        let decoded = try JSONDecoder().decode(AnnotationDocument.self, from: document.json())
        #expect(decoded == document)
        let before = try Canvas.bytes(#require(AnnotationRenderer.render(document, baseImage: base)))
        let after = try Canvas.bytes(#require(AnnotationRenderer.render(decoded, baseImage: base)))
        #expect(before.count == 320 * 240 * 4)
        #expect(before == after)
        let blank = try Canvas.bytes(#require(AnnotationRenderer.render(AnnotationDocument(image: base, scale: 1), baseImage: base)))
        #expect(blank != before)
    }

    @Test func documentsFromBeforeTheNewOptionsStillOpen() throws {
        let legacy = """
        {"size":[100,80],"scale":2,"items":[
          {"id":"6F1C1D52-6D5B-4E0B-9D62-1A2B3C4D5E6F","kind":"text","start":[1,2],"end":[1,2],"points":[],
           "color":{"red":1,"green":0,"blue":0,"alpha":1},"lineWidth":4,"filled":false,"cornerRadius":0,
           "text":"Hi","fontSize":24,"textBackground":true},
          {"id":"6F1C1D52-6D5B-4E0B-9D62-1A2B3C4D5E70","kind":"text","start":[1,2],"end":[1,2],"points":[],
           "color":{"red":1,"green":0,"blue":0,"alpha":1},"lineWidth":4,"filled":false,"cornerRadius":0,
           "text":"Hi","fontSize":24,"textBackground":false}],
         "style":{"enabled":false,"padding":64,"background":{"none":{}},"cornerRadius":12,"shadow":true,"aspect":"auto"}}
        """
        let document = try JSONDecoder().decode(AnnotationDocument.self, from: Data(legacy.utf8))
        #expect(document.counterStart == 1)
        #expect(document.items.map(\.textStyle) == [.pill, .shadowed])
        #expect(document.items[0].arrowStyle == .standard && document.items[0].control == nil && document.items[0].dash == .solid)
        #expect(document.items[0].fontWeight == .bold && document.items[0].textAlignment == .left)
    }

    private func arrow(_ style: AnnotationItem.ArrowStyle, y: CGFloat = 60) -> AnnotationItem {
        AnnotationItem(kind: .arrow, start: CGPoint(x: 20, y: y), end: CGPoint(x: 280, y: y), color: red, lineWidth: 6, arrowStyle: style)
    }

    private func render(_ item: AnnotationItem, on base: CGImage) throws -> CGImage {
        var document = AnnotationDocument(image: base, scale: 1)
        document.items = [item]
        return try #require(AnnotationRenderer.render(document, baseImage: base))
    }
}

extension Canvas {
    /// Every RGBA byte of the image, top row first.
    static func bytes(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }
}
