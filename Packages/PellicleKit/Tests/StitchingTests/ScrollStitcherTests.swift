import CoreGraphics
import Foundation
import Testing
@testable import Stitching

struct ScrollStitcherTests {
    static let width = 120
    static let headerRows = 40
    static let footerRows = 30
    static let frameRows = 300
    static var movingRows: Int { frameRows - headerRows - footerRows }

    @Test func stitchesFramesWithStickyBandsBackToTheOriginal() throws {
        let page = Page.make(contentRows: 1500, seed: 1)
        let tops = [0, 60, 60, 197, 200, 350, 540, 700, 905, 1100, 1270]
        let frames = try tops.map { try page.frame(top: $0) }

        let result = try #require(ScrollStitcher.stitch(frames))

        #expect(result.outcomes[0] == .started)
        #expect(result.outcomes[1] == .appended(offset: 60))
        #expect(result.outcomes[2] == .duplicate)
        #expect(result.outcomes[3] == .appended(offset: 137))
        #expect(result.outcomes[4] == .appended(offset: 3))
        #expect(result.outcomes.filter(\.isAccepted).count == 10)

        let expected = try page.fullImage()
        #expect(result.image.height == expected.height)
        #expect(result.image.width == expected.width)
        #expect(try Pixels(result.image).maxDifference(to: Pixels(expected)) == 0)
    }

    @Test func plainMovingRowsNextToTheFooterStillMatch() throws {
        var rng = SplitMix(seed: 13)
        let width = Self.width
        let textured = (0..<100).map { _ in (0..<width).flatMap { _ in rng.pixel() } }
        let plainRow: [UInt8] = Array([UInt8]([40, 44, 52, 255]).repeated(width).joined())
        let plain = Array(repeating: plainRow, count: 400)
        let base = Page.make(contentRows: 10, seed: 13)
        let page = Page(header: base.header, content: textured + plain, footer: base.footer)
        let previous = try #require(FrameSignature(image: try page.frame(top: 0)))
        let next = try #require(FrameSignature(image: try page.frame(top: 95)))

        #expect(FrameMatcher.match(previous, next).result == .offset(95))
        let match = FrameMatcher.match(previous, next, knownBands: (top: Self.headerRows, bottom: Self.footerRows))
        #expect(match.result == .offset(95))
    }

    @Test func toleratesCaptureNoise() throws {
        let page = Page.make(contentRows: 900, seed: 2)
        let tops = [0, 120, 250, 251, 400, 560, 670]
        var rng = SplitMix(seed: 99)
        let frames = try tops.map { try page.frame(top: $0, noise: &rng) }

        let result = try #require(ScrollStitcher.stitch(frames))

        #expect(result.outcomes.allSatisfy { $0.isAccepted })
        let expected = try page.fullImage()
        #expect(result.image.height == expected.height)
        #expect(try Pixels(result.image).maxDifference(to: Pixels(expected)) <= 1)
    }

    @Test func stitchesContentWithoutStickyBands() throws {
        let page = Page.make(contentRows: 1000, seed: 3, header: 0, footer: 0)
        let tops = [0, 200, 410, 600, 700]
        let frames = try tops.map { try page.frame(top: $0) }

        let result = try #require(ScrollStitcher.stitch(frames))

        #expect(result.outcomes.allSatisfy { $0.isAccepted })
        let expected = try page.fullImage()
        #expect(result.image.height == expected.height)
        #expect(try Pixels(result.image).maxDifference(to: Pixels(expected)) == 0)
    }

    @Test func skipsFramesThatDoNotOverlapAndKeepsGoing() throws {
        let page = Page.make(contentRows: 1500, seed: 4)
        let stranger = Page.make(contentRows: 400, seed: 5)
        var stitcher = ScrollStitcher()

        #expect(stitcher.add(try page.frame(top: 0)) == .started)
        #expect(stitcher.add(try page.frame(top: 150)) == .appended(offset: 150))
        #expect(stitcher.add(try stranger.frame(top: 0)) == .noMatch)
        #expect(stitcher.add(try page.frame(top: 1000)) == .noMatch)
        #expect(stitcher.add(try page.frame(top: 300)) == .appended(offset: 150))
        #expect(stitcher.frameCount == 3)
        #expect(stitcher.height == Self.frameRows + 300)
    }

    @Test func repeatingContentIsAmbiguous() throws {
        let page = Page.make(contentRows: 600, seed: 6, period: 20)
        var stitcher = ScrollStitcher()

        #expect(stitcher.add(try page.frame(top: 0)) == .started)
        #expect(stitcher.add(try page.frame(top: 50)) == .ambiguous)
        #expect(stitcher.frameCount == 1)
    }

    @Test func blankContentIsNotStitched() throws {
        let page = Page.make(contentRows: 600, seed: 7, blank: true)
        var stitcher = ScrollStitcher()

        #expect(stitcher.add(try page.frame(top: 0)) == .started)
        let outcome = stitcher.add(try page.frame(top: 80))
        #expect(outcome == .duplicate || outcome == .ambiguous)
        #expect(stitcher.frameCount == 1)
    }

    @Test func scrollHintPlacesTrailingBlankFrames() throws {
        let text = Page.make(contentRows: 900, seed: 14)
        let blank = Array(repeating: Array(repeating: UInt8(255), count: Self.width * 4), count: 400)
        let page = Page(header: text.header, content: text.content + blank, footer: text.footer)
        let tops = [0, 200, 400, 600, 800, 1000, 1070]
        let hints: [Int?] = [nil, 200, 200, 200, 200, 200, 70]
        let frames = try tops.map { try page.frame(top: $0) }
        let expected = try page.fullImage()

        let without = try #require(ScrollStitcher.stitch(frames))
        #expect(without.image.height < expected.height)

        let result = try #require(ScrollStitcher.stitch(frames, scrollHints: hints))
        #expect(result.outcomes.allSatisfy { $0.isAccepted })
        #expect(result.image.height == expected.height)
        #expect(try Pixels(result.image).maxDifference(to: Pixels(expected)) == 0)
    }

    @Test func scrollHintBreaksTiesBetweenRepeatingOffsets() throws {
        let page = Page.make(contentRows: 600, seed: 6, period: 20)
        var stitcher = ScrollStitcher()

        #expect(stitcher.add(try page.frame(top: 0)) == .started)
        #expect(stitcher.add(try page.frame(top: 50), scrollHint: 51) == .appended(offset: 50))
    }

    @Test func aHintNeverOverridesARealMatch() throws {
        let page = Page.make(contentRows: 900, seed: 15)
        var stitcher = ScrollStitcher()

        #expect(stitcher.add(try page.frame(top: 0)) == .started)
        #expect(stitcher.add(try page.frame(top: 120), scrollHint: 90) == .appended(offset: 120))
    }

    @Test func rejectsFramesOfAnotherSize() throws {
        let page = Page.make(contentRows: 600, seed: 8)
        var stitcher = ScrollStitcher()
        #expect(stitcher.add(try page.frame(top: 0)) == .started)
        let small = try #require(try page.frame(top: 50).cropping(to: CGRect(x: 0, y: 0, width: 60, height: 60)))
        #expect(stitcher.add(small) == .sizeMismatch)
    }

    @Test func composesASmallerPreview() throws {
        let page = Page.make(contentRows: 1000, seed: 9)
        var stitcher = ScrollStitcher()
        for top in [0, 150, 300, 450] {
            _ = stitcher.add(try page.frame(top: top))
        }
        let preview = try #require(stitcher.compose(scale: 0.5))
        #expect(preview.width == Self.width / 2)
        #expect(preview.height == (Self.frameRows + 450) / 2)
    }

    @Test func singleFrameComposesToItself() throws {
        let page = Page.make(contentRows: 600, seed: 10)
        let frame = try page.frame(top: 0)
        let result = try #require(ScrollStitcher.stitch([frame]))
        #expect(try Pixels(result.image).maxDifference(to: Pixels(frame)) == 0)
    }

    @Test func matcherReportsStickyBands() throws {
        let page = Page.make(contentRows: 800, seed: 11)
        let a = try #require(FrameSignature(image: try page.frame(top: 100)))
        let b = try #require(FrameSignature(image: try page.frame(top: 175)))
        let match = FrameMatcher.match(a, b)
        #expect(match.result == .offset(75))
        #expect(match.topBand >= Self.headerRows)
        #expect(match.bottomBand >= Self.footerRows)
    }
}

/// A synthetic page: a sticky header, varied scrolling content and a sticky footer, as RGBA rows.
struct Page {
    let header: [[UInt8]]
    let content: [[UInt8]]
    let footer: [[UInt8]]

    static func make(contentRows: Int, seed: UInt64, header: Int = ScrollStitcherTests.headerRows,
                     footer: Int = ScrollStitcherTests.footerRows, period: Int? = nil, blank: Bool = false) -> Page {
        var rng = SplitMix(seed: seed)
        let width = ScrollStitcherTests.width
        let headerRows = (0..<header).map { y in
            (0..<width).flatMap { x -> [UInt8] in
                let on = (x / 12 + y / 10) % 2 == 0
                return on ? [30, 60, 140, 255] : [235, 238, 245, 255]
            }
        }
        let footerRows = (0..<footer).map { y in
            (0..<width).flatMap { x -> [UInt8] in
                x % 30 < 20 && y % 15 > 4 ? [90, 90, 90, 255] : [250, 250, 250, 255]
            }
        }

        var rows: [[UInt8]] = []
        if blank {
            rows = Array(repeating: Array(repeating: 255, count: width * 4), count: contentRows)
        } else if let period {
            let tile = (0..<period).map { _ in (0..<width).flatMap { _ in rng.pixel() } }
            rows = (0..<contentRows).map { tile[$0 % period] }
        } else {
            var lineBlocks: [(Int, Int)] = []
            for y in 0..<contentRows {
                switch (y / 100) % 3 {
                case 0:
                    let band = UInt8(truncatingIfNeeded: (y / 7) * 37)
                    rows.append((0..<width).flatMap { x -> [UInt8] in
                        x < 30 ? rng.pixel() : [band, UInt8(truncatingIfNeeded: Int(band) &+ y), 200, 255]
                    })
                case 1:
                    rows.append((0..<width).flatMap { _ in rng.pixel() })
                default:
                    if y % 14 == 0 {
                        lineBlocks = []
                        var x = 4
                        while x < width - 10 {
                            let length = Int(rng.next() % 20) + 4
                            lineBlocks.append((x, min(x + length, width - 4)))
                            x += length + Int(rng.next() % 6) + 3
                        }
                    }
                    let ink = y % 14 < 10
                    rows.append((0..<width).flatMap { x -> [UInt8] in
                        ink && lineBlocks.contains { x >= $0.0 && x < $0.1 } ? [20, 20, 30, 255] : [255, 255, 255, 255]
                    })
                }
            }
        }
        return Page(header: headerRows, content: rows, footer: footerRows)
    }

    func frame(top: Int) throws -> CGImage {
        var rng = SplitMix(seed: 0)
        return try frame(top: top, noise: &rng, amount: 0)
    }

    func frame(top: Int, noise rng: inout SplitMix, amount: Int = 1) throws -> CGImage {
        let moving = ScrollStitcherTests.frameRows - header.count - footer.count
        var rows = header + Array(content[top..<(top + moving)]) + footer
        if amount > 0 {
            for index in rows.indices {
                for byte in rows[index].indices where byte % 4 != 3 {
                    let delta = Int(rng.next() % UInt64(amount * 2 + 1)) - amount
                    rows[index][byte] = UInt8(clamping: Int(rows[index][byte]) + delta)
                }
            }
        }
        return try makeImage(rows)
    }

    func fullImage() throws -> CGImage {
        try makeImage(header + content + footer)
    }

    private func makeImage(_ rows: [[UInt8]]) throws -> CGImage {
        let width = ScrollStitcherTests.width
        let provider = try #require(CGDataProvider(data: Data(rows.flatMap { $0 }) as CFData))
        return try #require(CGImage(
            width: width, height: rows.count, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }
}

extension Array {
    func repeated(_ count: Int) -> [[Element]] {
        Array<[Element]>(repeating: self, count: count)
    }
}

struct Pixels {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init(_ image: CGImage) throws {
        width = image.width
        height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        try #require(drawn)
        self.bytes = bytes
    }

    func maxDifference(to other: Pixels) -> Int {
        guard width == other.width, height == other.height else { return .max }
        return zip(bytes, other.bytes).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
    }
}

struct SplitMix {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func pixel() -> [UInt8] {
        let value = next()
        return [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value >> 16), 255]
    }
}
