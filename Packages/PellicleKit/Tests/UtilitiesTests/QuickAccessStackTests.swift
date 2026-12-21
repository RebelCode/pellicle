import CoreGraphics
import Testing
@testable import Utilities

@Suite struct QuickAccessStackTests {
    private let visible = CGRect(x: 0, y: 40, width: 1440, height: 820)
    private let sizes = [CGSize(width: 256, height: 160), CGSize(width: 200, height: 120), CGSize(width: 168, height: 172)]

    @Test func bottomLeftStacksUpFromTheCorner() {
        let origins = QuickAccessStack.origins(cardSizes: sizes, in: visible, corner: .bottomLeft, margin: 16, spacing: 12)
        #expect(origins == [CGPoint(x: 16, y: 56), CGPoint(x: 16, y: 228), CGPoint(x: 16, y: 360)])
    }

    @Test func bottomRightAlignsEachCardToTheRightEdge() {
        let origins = QuickAccessStack.origins(cardSizes: sizes, in: visible, corner: .bottomRight, margin: 16, spacing: 12)
        for (origin, size) in zip(origins, sizes) {
            #expect(origin.x + size.width == visible.maxX - 16)
        }
        #expect(origins.map(\.y) == [56, 228, 360])
    }

    @Test func topCornersStackDownFromUnderTheTopEdge() {
        for corner in [QuickAccessCorner.topLeft, .topRight] {
            let origins = QuickAccessStack.origins(cardSizes: sizes, in: visible, corner: corner, margin: 16, spacing: 12)
            #expect(origins[0].y + sizes[0].height == visible.maxY - 16)
            for index in origins.indices.dropFirst() {
                // Each newer card sits fully below the one before it, with the spacing between them.
                #expect(origins[index].y + sizes[index].height == origins[index - 1].y - 12)
            }
            #expect(origins.allSatisfy { corner.isLeft ? $0.x == 16 : $0.x > visible.midX })
        }
    }

    @Test func everyCornerStaysInsideTheVisibleFrame() {
        for corner in QuickAccessCorner.allCases {
            let origins = QuickAccessStack.origins(cardSizes: sizes, in: visible, corner: corner, margin: 16, spacing: 12)
            for (origin, size) in zip(origins, sizes) {
                #expect(visible.contains(CGRect(origin: origin, size: size)), "\(corner)")
            }
        }
    }

    @Test func emptyStackHasNoOrigins() {
        #expect(QuickAccessStack.origins(cardSizes: [], in: visible, corner: .topRight, margin: 16, spacing: 12).isEmpty)
        #expect(QuickAccessStack.height(cardSizes: [], spacing: 12) == 0)
    }

    @Test func heightCountsSpacingAfterEachCard() {
        let height = QuickAccessStack.height(cardSizes: sizes, spacing: 12)
        #expect(height == CGFloat(160 + 120 + 172 + 36), "\(height)")
    }

    @Test func cornerFlagsAndStoredValuesStayStable() {
        #expect(QuickAccessCorner.allCases.filter(\.isTop) == [.topLeft, .topRight])
        #expect(QuickAccessCorner.allCases.filter(\.isLeft) == [.topLeft, .bottomLeft])
        // Settings saved before the top corners existed still read back.
        #expect(QuickAccessCorner(rawValue: "bottomLeft") == .bottomLeft)
        #expect(QuickAccessCorner(rawValue: "bottomRight") == .bottomRight)
        #expect(QuickAccessCorner(rawValue: "middle") == nil)
    }

    @Test func restoreKeepsTheNewestAndPutsThemOldestFirst() {
        #expect(QuickAccessStack.restoreOrder(newestFirst: [9, 8, 7, 6, 5, 4, 3], limit: 5) == [5, 6, 7, 8, 9])
        #expect(QuickAccessStack.restoreOrder(newestFirst: [2, 1], limit: 5) == [1, 2])
        #expect(QuickAccessStack.restoreOrder(newestFirst: [2, 1], limit: 0).isEmpty)
    }
}

@Suite struct QuickAccessDisplayTests {
    private let displays = ["MAIN", "LEFT", "RIGHT"]

    @Test func rawValuesRoundTrip() {
        for display in [QuickAccessDisplay.pointer, .capture, .main, .display("37D8832A-2D66-02CA-B9F7-8F30A301B230")] {
            #expect(QuickAccessDisplay(rawValue: display.rawValue) == display)
        }
        #expect(QuickAccessDisplay(rawValue: "display:") == nil)
        #expect(QuickAccessDisplay(rawValue: "somewhere") == nil)
    }

    @Test func pointerAndMainResolve() {
        #expect(QuickAccessDisplay.pointer.resolve(displayIDs: displays, pointerIndex: 2, captureIndex: 1) == 2)
        #expect(QuickAccessDisplay.main.resolve(displayIDs: displays, pointerIndex: 2, captureIndex: 1) == 0)
    }

    @Test func captureFallsBackToThePointer() {
        #expect(QuickAccessDisplay.capture.resolve(displayIDs: displays, pointerIndex: 2, captureIndex: 1) == 1)
        #expect(QuickAccessDisplay.capture.resolve(displayIDs: displays, pointerIndex: 2, captureIndex: nil) == 2)
        #expect(QuickAccessDisplay.capture.resolve(displayIDs: displays, pointerIndex: 2, captureIndex: 7) == 2)
    }

    @Test func aChosenDisplayIsUsedOnlyWhileConnected() {
        #expect(QuickAccessDisplay.display("LEFT").resolve(displayIDs: displays, pointerIndex: 2, captureIndex: nil) == 1)
        #expect(QuickAccessDisplay.display("UNPLUGGED").resolve(displayIDs: displays, pointerIndex: 2, captureIndex: nil) == 2)
    }

    @Test func badPointerIndexFallsToMainAndNoDisplaysIsZero() {
        #expect(QuickAccessDisplay.pointer.resolve(displayIDs: displays, pointerIndex: 9, captureIndex: nil) == 0)
        #expect(QuickAccessDisplay.display("LEFT").resolve(displayIDs: [], pointerIndex: 0, captureIndex: nil) == 0)
    }
}

@Suite struct RetinaScalingTests {
    @Test func halvesARetinaCapture() {
        let size = RetinaScaling.oneXPixelSize(width: 2880, height: 1800, scale: 2)
        #expect(size?.width == 1440 && size?.height == 900)
    }

    @Test func roundsOddSizesAndNeverReachesZero() {
        let odd = RetinaScaling.oneXPixelSize(width: 301, height: 1, scale: 2)
        #expect(odd?.width == 151 && odd?.height == 1)
        let third = RetinaScaling.oneXPixelSize(width: 300, height: 200, scale: 3)
        #expect(third?.width == 100 && third?.height == 67)
    }

    @Test func leavesOneXAndEmptyImagesAlone() {
        #expect(RetinaScaling.oneXPixelSize(width: 1440, height: 900, scale: 1) == nil)
        #expect(RetinaScaling.oneXPixelSize(width: 0, height: 900, scale: 2) == nil)
    }
}

@Suite struct QuickAccessCopyTextCommandTests {
    @Test func commandTCopiesText() {
        #expect(QuickAccessCommand.command(keyCode: 17, characters: "t", command: true, shift: false) == .copyText)
        #expect(QuickAccessCommand.command(keyCode: 17, characters: "t", command: false, shift: false) == nil)
        #expect(QuickAccessCommand.command(keyCode: 17, characters: "T", command: true, shift: true) == nil)
    }
}
