import CoreGraphics
import Foundation
import Testing
@testable import Stitching

/// Horizontal frames are built by swapping rows and columns of the vertical test pages in plain
/// arrays, independently of the stitcher's own Core Graphics transpose.
struct HorizontalStitchingTests {
    @Test func stitchesRightwardFramesWithStickyColumnsBackToTheOriginal() throws {
        let page = WidePage(Page.make(contentRows: 1500, seed: 21))
        let lefts = [0, 60, 60, 197, 200, 350, 540, 700, 905, 1100, 1270]
        let frames = try lefts.map { try page.frame(left: $0) }

        let result = try #require(ScrollStitcher.stitch(frames))

        #expect(result.axis == .horizontal)
        #expect(result.outcomes[1] == .appended(offset: 60))
        #expect(result.outcomes[2] == .duplicate)
        #expect(result.outcomes[3] == .appended(offset: 137))
        #expect(result.outcomes[4] == .appended(offset: 3))
        #expect(result.outcomes.filter(\.isAccepted).count == 10)
        let expected = try page.fullImage()
        #expect(result.image.width == expected.width)
        #expect(result.image.height == expected.height)
        #expect(try Pixels(result.image).maxDifference(to: Pixels(expected)) == 0)
    }

    @Test func toleratesCaptureNoiseSideways() throws {
        let page = WidePage(Page.make(contentRows: 900, seed: 22))
        var rng = SplitMix(seed: 23)
        let frames = try [0, 120, 250, 251, 400, 560, 670].map { try page.frame(left: $0, noise: &rng) }

        let result = try #require(ScrollStitcher.stitch(frames))

        #expect(result.axis == .horizontal)
        #expect(result.outcomes.allSatisfy { $0.isAccepted })
        let expected = try page.fullImage()
        #expect(result.image.width == expected.width)
        #expect(try Pixels(result.image).maxDifference(to: Pixels(expected)) <= 1)
    }

    @Test func stitchesSidewaysWithoutStickyColumns() throws {
        let page = WidePage(Page.make(contentRows: 1000, seed: 24, header: 0, footer: 0))
        let frames = try [0, 200, 410, 600, 700].map { try page.frame(left: $0) }

        let result = try #require(ScrollStitcher.stitch(frames))

        #expect(result.outcomes.allSatisfy { $0.isAccepted })
        let expected = try page.fullImage()
        #expect(try Pixels(result.image).maxDifference(to: Pixels(expected)) == 0)
    }

    @Test func onceTheDirectionIsKnownTheOtherIsLeftOut() throws {
        let tall = Page.make(contentRows: 1200, seed: 25)
        let wide = WidePage(tall)
        var stitcher = ScrollStitcher()

        #expect(stitcher.add(try wide.frame(left: 0)) == .started)
        #expect(stitcher.axis == nil)
        #expect(stitcher.add(try wide.frame(left: 150)) == .appended(offset: 150))
        #expect(stitcher.axis == .horizontal)
        let rotated = try #require(ScrollStitcher.transpose(try tall.frame(top: 300)))
        #expect(stitcher.add(try wide.frame(left: 300)) == .appended(offset: 150))
        #expect(stitcher.add(rotated) == .duplicate)
        #expect(stitcher.width == ScrollStitcherTests.frameRows + 300)
        #expect(stitcher.height == ScrollStitcherTests.width)
        #expect(stitcher.length == stitcher.width)
    }

    @Test func verticalCapturesStillLockDownwards() throws {
        let page = Page.make(contentRows: 900, seed: 26)
        var stitcher = ScrollStitcher()
        _ = stitcher.add(try page.frame(top: 0))
        #expect(stitcher.add(try page.frame(top: 100), hintAxis: .horizontal) == .appended(offset: 100))
        #expect(stitcher.axis == .vertical)
        #expect(stitcher.height == ScrollStitcherTests.frameRows + 100)
        #expect(stitcher.width == ScrollStitcherTests.width)
    }

    @Test func aSidewaysHintPlacesTrailingBlankColumns() throws {
        let text = Page.make(contentRows: 900, seed: 27)
        let blank = Array(repeating: Array(repeating: UInt8(255), count: ScrollStitcherTests.width * 4), count: 400)
        let page = WidePage(Page(header: text.header, content: text.content + blank, footer: text.footer))
        let lefts = [0, 200, 400, 600, 800, 1000, 1070]
        let hints: [Int?] = [nil, 200, 200, 200, 200, 200, 70]
        let frames = try lefts.map { try page.frame(left: $0) }
        let expected = try page.fullImage()

        let without = try #require(ScrollStitcher.stitch(frames))
        #expect(without.image.width < expected.width)

        let result = try #require(ScrollStitcher.stitch(frames, scrollHints: hints, hintAxis: .horizontal))
        #expect(result.outcomes.allSatisfy { $0.isAccepted })
        #expect(result.image.width == expected.width)
        #expect(try Pixels(result.image).maxDifference(to: Pixels(expected)) == 0)
    }

    @Test func composesASidewaysPreview() throws {
        let page = WidePage(Page.make(contentRows: 1000, seed: 28))
        var stitcher = ScrollStitcher()
        for left in [0, 150, 300, 450] {
            _ = stitcher.add(try page.frame(left: left))
        }
        let preview = try #require(stitcher.compose(scale: 0.5))
        #expect(preview.width == (ScrollStitcherTests.frameRows + 450) / 2)
        #expect(preview.height == ScrollStitcherTests.width / 2)
    }

    @Test func aSingleFrameComposesToItselfBeforeTheDirectionIsKnown() throws {
        let frame = try WidePage(Page.make(contentRows: 600, seed: 29)).frame(left: 0)
        var stitcher = ScrollStitcher()
        _ = stitcher.add(frame)
        let image = try #require(stitcher.compose())
        #expect(try Pixels(image).maxDifference(to: Pixels(frame)) == 0)
        #expect(stitcher.frameCount == 1)
        #expect(stitcher.width == frame.width && stitcher.height == frame.height)
    }

    @Test func transposeSwapsRowsAndColumnsExactly() throws {
        let page = Page.make(contentRows: 600, seed: 30)
        let frame = try page.frame(top: 40)
        let transposed = try #require(ScrollStitcher.transpose(frame))
        let expected = try WidePage(page).frame(left: 40)

        #expect(transposed.width == frame.height && transposed.height == frame.width)
        #expect(try Pixels(transposed).maxDifference(to: Pixels(expected)) == 0)
        let back = try #require(ScrollStitcher.transpose(transposed))
        #expect(try Pixels(back).maxDifference(to: Pixels(frame)) == 0)
    }
}

/// A vertical test page turned on its side: its header becomes a sticky left column, its footer a
/// sticky right column, and its content scrolls in from the right.
struct WidePage {
    let page: Page

    init(_ page: Page) {
        self.page = page
    }

    func frame(left: Int) throws -> CGImage {
        var rng = SplitMix(seed: 0)
        return try frame(left: left, noise: &rng, amount: 0)
    }

    func frame(left: Int, noise rng: inout SplitMix, amount: Int = 1) throws -> CGImage {
        let moving = ScrollStitcherTests.frameRows - page.header.count - page.footer.count
        var rows = page.header + Array(page.content[left..<(left + moving)]) + page.footer
        if amount > 0 {
            for index in rows.indices {
                for byte in rows[index].indices where byte % 4 != 3 {
                    let delta = Int(rng.next() % UInt64(amount * 2 + 1)) - amount
                    rows[index][byte] = UInt8(clamping: Int(rows[index][byte]) + delta)
                }
            }
        }
        return try Self.image(Self.swapped(rows))
    }

    func fullImage() throws -> CGImage {
        try Self.image(Self.swapped(page.header + page.content + page.footer))
    }

    /// Row r, column c of the result is row c, column r of the input; pixels are 4 bytes.
    static func swapped(_ rows: [[UInt8]]) -> [[UInt8]] {
        let columns = rows[0].count / 4
        return (0..<columns).map { column in
            rows.flatMap { $0[(column * 4)..<(column * 4 + 4)] }
        }
    }

    static func image(_ rows: [[UInt8]]) throws -> CGImage {
        let width = rows[0].count / 4
        let provider = try #require(CGDataProvider(data: Data(rows.flatMap { $0 }) as CFData))
        return try #require(CGImage(
            width: width, height: rows.count, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }
}
