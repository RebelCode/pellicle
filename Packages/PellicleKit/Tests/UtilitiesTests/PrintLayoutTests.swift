import CoreGraphics
import Testing
import Utilities

struct PrintLayoutTests {
    private let letter = CGSize(width: 540, height: 720)

    @Test func wideImagesPrintLandscape() {
        #expect(PrintLayout.orientation(pixelWidth: 3024, pixelHeight: 1964) == .landscape)
        #expect(PrintLayout.orientation(pixelWidth: 800, pixelHeight: 1200) == .portrait)
        #expect(PrintLayout.orientation(pixelWidth: 500, pixelHeight: 500) == .portrait)
    }

    @Test func smallImagesKeepTheirPointSize() {
        let size = PrintLayout.printedSize(pixelWidth: 400, pixelHeight: 300, scale: 2, printable: letter)
        #expect(size == CGSize(width: 200, height: 150))
    }

    @Test func largeImagesShrinkToFitAtTheirAspectRatio() {
        let size = PrintLayout.printedSize(pixelWidth: 3000, pixelHeight: 1000, scale: 1, printable: letter)
        #expect(size.width == 540)
        #expect(size.height == 180)
        let tall = PrintLayout.printedSize(pixelWidth: 1000, pixelHeight: 4000, scale: 1, printable: letter)
        #expect(tall.height == 720)
        #expect(tall.width == 180)
    }

    @Test func badInputsDontProduceNonsense() {
        #expect(PrintLayout.printedSize(pixelWidth: 0, pixelHeight: 10, scale: 2, printable: letter) == .zero)
        #expect(PrintLayout.printedSize(pixelWidth: 100, pixelHeight: 100, scale: .nan, printable: letter) == CGSize(width: 100, height: 100))
        #expect(PrintLayout.printedSize(pixelWidth: 100, pixelHeight: 50, scale: 1, printable: .zero) == CGSize(width: 100, height: 50))
    }
}
