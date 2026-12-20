import CoreGraphics
import Testing
import Utilities

struct PreviewTileTests {
    private let tile = CGSize(width: 72, height: 48)
    private let aspects: ClosedRange<CGFloat> = 0.75...3

    @Test func screenFilledCapturesFillTheTileWidth() {
        #expect(PreviewTile.shownSize(pixelWidth: 2880, pixelHeight: 1800, tile: tile, aspects: aspects) == CGSize(width: 72, height: 45))
        #expect(PreviewTile.shownSize(pixelWidth: 1500, pixelHeight: 1000, tile: tile, aspects: aspects) == CGSize(width: 72, height: 48))
    }

    @Test func squareAndPortraitCapturesKeepTheirShape() {
        #expect(PreviewTile.shownSize(pixelWidth: 800, pixelHeight: 800, tile: tile, aspects: aspects) == CGSize(width: 48, height: 48))
        #expect(PreviewTile.shownSize(pixelWidth: 900, pixelHeight: 1200, tile: tile, aspects: aspects) == CGSize(width: 36, height: 48))
    }

    @Test func extremeShapesAreHeldToTheRange() {
        #expect(PreviewTile.shownSize(pixelWidth: 1000, pixelHeight: 12_000, tile: tile, aspects: aspects) == CGSize(width: 36, height: 48))
        #expect(PreviewTile.shownSize(pixelWidth: 3000, pixelHeight: 100, tile: tile, aspects: aspects) == CGSize(width: 72, height: 24))
    }

    @Test func emptySizesFallBackToTheTile() {
        #expect(PreviewTile.shownSize(pixelWidth: 0, pixelHeight: 10, tile: tile, aspects: aspects) == tile)
    }

    @Test func tallPicturesKeepTheirTop() {
        #expect(PreviewTile.crop(pixelWidth: 1000, pixelHeight: 12_000, to: 0.75) == CGRect(x: 0, y: 0, width: 1000, height: 1333))
    }

    @Test func widePicturesKeepTheirMiddle() {
        #expect(PreviewTile.crop(pixelWidth: 3000, pixelHeight: 100, to: 3) == CGRect(x: 1350, y: 0, width: 300, height: 100))
    }

    @Test func matchingShapesKeepEverything() {
        #expect(PreviewTile.crop(pixelWidth: 2880, pixelHeight: 1800, to: 1.6) == CGRect(x: 0, y: 0, width: 2880, height: 1800))
        #expect(PreviewTile.crop(pixelWidth: 0, pixelHeight: 10, to: 1) == .zero)
    }
}
