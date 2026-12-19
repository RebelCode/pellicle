import CoreGraphics
import Testing
@testable import Utilities

@Suite struct QuickAccessLayoutTests {
    @Test func screenshotKeepsItsAspectRatio() {
        let card = QuickAccessLayout.cardSize(for: CGSize(width: 1440, height: 900), size: .medium)
        #expect(card == CGSize(width: 256, height: 160))
    }

    @Test func eachSizeIsLargerThanTheLast() {
        let content = CGSize(width: 1600, height: 1000)
        let widths = QuickAccessSize.allCases.map { QuickAccessLayout.cardSize(for: content, size: $0).width }
        #expect(widths == widths.sorted() && Set(widths).count == 3)
    }

    @Test func tallCaptureIsHeightBoundAndKeepsMinimumWidth() {
        let card = QuickAccessLayout.cardSize(for: CGSize(width: 800, height: 12_000), size: .medium)
        #expect(card.height == QuickAccessSize.medium.maximum.height)
        #expect(card.width == QuickAccessLayout.minimumCard.width)
    }

    @Test func wideCaptureKeepsMinimumHeight() {
        let card = QuickAccessLayout.cardSize(for: CGSize(width: 3000, height: 200), size: .small)
        #expect(card == CGSize(width: QuickAccessSize.small.maximum.width, height: QuickAccessLayout.minimumCard.height))
    }

    @Test func smallCaptureIsNotUpscaled() {
        let card = QuickAccessLayout.cardSize(for: CGSize(width: 220, height: 140), size: .large)
        #expect(card == CGSize(width: 220, height: 140))
        let tiny = QuickAccessLayout.cardSize(for: CGSize(width: 40, height: 30), size: .large)
        #expect(tiny == QuickAccessLayout.minimumCard)
    }

    @Test func recordingIsMeasuredAgainstTheAreaItRecorded() {
        let pixels = CGSize(width: 1440, height: 900)
        #expect(QuickAccessLayout.videoContentSize(pixelSize: pixels, recordedArea: CGSize(width: 720, height: 450), fallbackScale: 1) == CGSize(width: 720, height: 450))
        #expect(QuickAccessLayout.videoContentSize(pixelSize: pixels, recordedArea: CGSize(width: 1440, height: 900), fallbackScale: 2) == pixels)
    }

    @Test func recordingWithoutAnAreaUsesTheFallbackScale() {
        let pixels = CGSize(width: 1440, height: 900)
        #expect(QuickAccessLayout.videoContentSize(pixelSize: pixels, recordedArea: nil, fallbackScale: 2) == CGSize(width: 720, height: 450))
        #expect(QuickAccessLayout.videoContentSize(pixelSize: pixels, recordedArea: .zero, fallbackScale: 1) == pixels)
        #expect(QuickAccessLayout.videoContentSize(pixelSize: .zero, recordedArea: CGSize(width: 10, height: 10), fallbackScale: 2) == .zero)
    }

    @Test func emptyContentFallsBackToMaximum() {
        #expect(QuickAccessLayout.cardSize(for: .zero, size: .large) == QuickAccessSize.large.maximum)
    }

    @Test func aspectFitShowsTheWholeContentCentred() {
        let bounds = CGRect(x: 0, y: 0, width: 168, height: 172)
        let fitted = QuickAccessLayout.aspectFit(CGSize(width: 800, height: 12_000), in: bounds)
        #expect(abs(fitted.height - 172) < 0.001)
        #expect(abs(fitted.width - 172 * 800 / 12_000) < 0.001)
        #expect(abs(fitted.midX - bounds.midX) < 0.001)
        #expect(QuickAccessLayout.isLetterboxed(CGSize(width: 800, height: 12_000), in: bounds))
        #expect(!QuickAccessLayout.isLetterboxed(CGSize(width: 1440, height: 900), in: CGRect(x: 0, y: 0, width: 256, height: 160)))
    }

    @Test func aspectFitNeverUpscales() {
        let fitted = QuickAccessLayout.aspectFit(CGSize(width: 40, height: 30), in: CGRect(x: 0, y: 0, width: 200, height: 100))
        #expect(fitted == CGRect(x: 80, y: 35, width: 40, height: 30))
    }
}

@Suite struct QuickAccessSwipeTests {
    @Test func shortSwipeSettles() {
        #expect(QuickAccessSwipe.outcome(offset: -30, edgeDirection: -1, cardWidth: 256) == .settle)
    }

    @Test func swipeTowardTheEdgeCloses() {
        #expect(QuickAccessSwipe.outcome(offset: -120, edgeDirection: -1, cardWidth: 256) == .close)
        #expect(QuickAccessSwipe.outcome(offset: 120, edgeDirection: 1, cardWidth: 256) == .close)
    }

    @Test func swipeAwayFromTheEdgeSaves() {
        #expect(QuickAccessSwipe.outcome(offset: 120, edgeDirection: -1, cardWidth: 256) == .save)
        #expect(QuickAccessSwipe.outcome(offset: -120, edgeDirection: 1, cardWidth: 256) == .save)
    }

    @Test func flingCountsBeforeTheThreshold() {
        #expect(QuickAccessSwipe.outcome(offset: -40, velocity: -1500, edgeDirection: -1, cardWidth: 256) == .close)
        #expect(QuickAccessSwipe.outcome(offset: 40, velocity: 1500, edgeDirection: -1, cardWidth: 256) == .save)
    }

    @Test func flingAgainstTheOffsetSettles() {
        #expect(QuickAccessSwipe.outcome(offset: -40, velocity: 1500, edgeDirection: -1, cardWidth: 256) == .settle)
    }

    @Test func inwardTravelResistsPastTheThreshold() {
        let width: CGFloat = 256
        #expect(QuickAccessSwipe.displayedOffset(50, edgeDirection: -1, cardWidth: width) == 50)
        let far = QuickAccessSwipe.displayedOffset(400, edgeDirection: -1, cardWidth: width)
        #expect(far > width * 0.4 && far < width * 0.4 + width * 0.25)
        #expect(QuickAccessSwipe.displayedOffset(-400, edgeDirection: -1, cardWidth: width) == -400)
    }
}

@Suite struct QuickAccessCommandTests {
    @Test func mapsShortcuts() {
        #expect(QuickAccessCommand.command(keyCode: 8, characters: "c", command: true, shift: false) == .copy)
        #expect(QuickAccessCommand.command(keyCode: 1, characters: "s", command: true, shift: false) == .save)
        #expect(QuickAccessCommand.command(keyCode: 1, characters: "S", command: true, shift: true) == .saveAs)
        #expect(QuickAccessCommand.command(keyCode: 14, characters: "e", command: true, shift: false) == .annotate)
        #expect(QuickAccessCommand.command(keyCode: 35, characters: "p", command: true, shift: false) == .pin)
        #expect(QuickAccessCommand.command(keyCode: 49, characters: " ", command: false, shift: false) == .quickLook)
        #expect(QuickAccessCommand.command(keyCode: 13, characters: "w", command: true, shift: false) == .close)
        for code: UInt16 in [53, 51, 117] {
            #expect(QuickAccessCommand.command(keyCode: code, characters: "", command: false, shift: false) == .close)
        }
    }

    @Test func ignoresPlainLettersAndUnknownKeys() {
        #expect(QuickAccessCommand.command(keyCode: 8, characters: "c", command: false, shift: false) == nil)
        #expect(QuickAccessCommand.command(keyCode: 0, characters: "a", command: true, shift: false) == nil)
        #expect(QuickAccessCommand.command(keyCode: 8, characters: "C", command: true, shift: true) == nil)
    }
}
