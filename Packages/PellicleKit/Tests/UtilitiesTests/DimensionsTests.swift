import CoreGraphics
import Testing
@testable import Utilities

@Suite struct DimensionsTests {
    @Test func pixelsUseTheMultiplicationSign() {
        #expect(Dimensions.pixels(1280, 800) == "1280 × 800")
    }

    @Test func pointsRoundToWholePoints() {
        #expect(Dimensions.points(CGSize(width: 639.6, height: 400.4)) == "640 × 400")
    }

    @Test func scaleSuffixOnlyForWholeMultiples() {
        #expect(Dimensions.scaleSuffix(pixelWidth: 1280, pointWidth: 640) == "@2x")
        #expect(Dimensions.scaleSuffix(pixelWidth: 1920, pointWidth: 640) == "@3x")
        #expect(Dimensions.scaleSuffix(pixelWidth: 640, pointWidth: 640) == nil)
        #expect(Dimensions.scaleSuffix(pixelWidth: 960, pointWidth: 640) == nil)
        #expect(Dimensions.scaleSuffix(pixelWidth: 1280, pointWidth: 0) == nil)
    }
}
