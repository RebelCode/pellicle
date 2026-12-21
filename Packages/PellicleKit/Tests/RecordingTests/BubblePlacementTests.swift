import CoreGraphics
import Recording
import Testing

struct BubblePlacementTests {
    private let area = CGRect(x: 100, y: 50, width: 800, height: 500)
    private let size = CGSize(width: 180, height: 180)

    @Test func defaultsToTheBottomTrailingCorner() {
        let frame = BubblePlacement.frame(size: size, in: area, anchor: nil)
        #expect(frame.maxX == area.maxX - BubblePlacement.inset)
        #expect(frame.minY == area.minY + BubblePlacement.inset)
    }

    @Test func anchorRoundTrips() {
        let frame = CGRect(x: 400, y: 200, width: 180, height: 180)
        let anchor = BubblePlacement.anchor(for: frame, in: area)
        #expect(BubblePlacement.frame(size: size, in: area, anchor: anchor) == frame)
    }

    @Test func cornerAnchorSurvivesAnotherAreaAndSize() {
        let corner = BubblePlacement.anchor(for: BubblePlacement.frame(size: size, in: area, anchor: CGPoint(x: 0, y: 1)), in: area)
        let other = CGRect(x: 0, y: 0, width: 400, height: 300)
        let small = CGSize(width: 100, height: 100)
        let frame = BubblePlacement.frame(size: small, in: other, anchor: corner)
        #expect(frame.minX == other.minX + BubblePlacement.inset)
        #expect(frame.maxY == other.maxY - BubblePlacement.inset)
    }

    @Test func settleKeepsTheBubbleInside() {
        let dragged = CGRect(x: 950, y: -40, width: 180, height: 180)
        let settled = BubblePlacement.settle(dragged, in: area)
        #expect(settled.maxX == area.maxX - BubblePlacement.inset)
        #expect(settled.minY == area.minY + BubblePlacement.inset)
    }

    @Test func settleSnapsToEdgesAndCentre() {
        let nearLeft = CGRect(x: area.minX + BubblePlacement.inset + 9, y: 300, width: 180, height: 180)
        #expect(BubblePlacement.settle(nearLeft, in: area).minX == area.minX + BubblePlacement.inset)
        let nearCentre = CGRect(x: area.midX - 90 + 8, y: 300, width: 180, height: 180)
        #expect(BubblePlacement.settle(nearCentre, in: area).midX == area.midX)
        let free = CGRect(x: 300, y: 180, width: 180, height: 180)
        #expect(BubblePlacement.settle(free, in: area) == free)
    }

    @Test func settlePicksTheNearestSnap() {
        let tight = CGRect(x: 0, y: 0, width: 222, height: 400)
        let atFarEdge = CGRect(x: 26, y: 100, width: 180, height: 180)
        #expect(BubblePlacement.settle(atFarEdge, in: tight).minX == 26)
    }

    @Test func fittedHeightNeverOutgrowsATinyArea() {
        let height = BubblePlacement.fittedHeight(preferred: 200, aspect: 1, area: CGSize(width: 60, height: 60))
        #expect(height <= 30)
    }

    @Test func keystrokesStepAsideFromTheBubble() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 120)
        let pill = CGRect(x: 120, y: 16, width: 160, height: 50)
        let bubble = CGRect(x: 230, y: 16, width: 154, height: 154)
        let moved = BubblePlacement.avoiding(pill, obstacle: bubble, within: bounds)
        #expect(moved.maxX == bubble.minX - 12)
        #expect(moved.minY == pill.minY)
        let left = CGRect(x: 16, y: 16, width: 154, height: 154)
        #expect(BubblePlacement.avoiding(pill, obstacle: left, within: bounds).minX == left.maxX + 12)
        #expect(BubblePlacement.avoiding(pill, obstacle: nil, within: bounds) == pill)
        let clear = CGRect(x: 300, y: 80, width: 50, height: 50)
        #expect(BubblePlacement.avoiding(pill, obstacle: clear, within: bounds) == pill)
        let wide = CGRect(x: 40, y: 16, width: 320, height: 154)
        #expect(BubblePlacement.avoiding(pill, obstacle: wide, within: bounds) == pill)
    }

    @Test func fittedHeightShrinksForSmallAreas() {
        #expect(BubblePlacement.fittedHeight(preferred: 180, aspect: 1, area: CGSize(width: 1600, height: 900)) == 180)
        #expect(BubblePlacement.fittedHeight(preferred: 180, aspect: 1, area: CGSize(width: 300, height: 200)) == 84)
        #expect(BubblePlacement.fittedHeight(preferred: 180, aspect: 4.0 / 3, area: CGSize(width: 240, height: 600)) == 76)
        #expect(BubblePlacement.fittedHeight(preferred: 180, aspect: 1, area: CGSize(width: 80, height: 80)) == 48)
    }
}

struct BubbleAvoidingVerticallyTests {
    /// A narrow vertical picture where the bubble takes most of the width near the bottom.
    private let frame = CGRect(x: 0, y: 0, width: 450, height: 800)
    private let bubble = CGRect(x: 170, y: 40, width: 250, height: 250)
    private let pill = CGRect(x: 125, y: 60, width: 200, height: 60)

    @Test func noRoomBesideStandsClearAbove() {
        let band = frame.insetBy(dx: 16, dy: 0)
        let moved = BubblePlacement.avoiding(pill, obstacle: bubble, within: band, frame: frame)
        #expect(!moved.intersects(bubble))
        #expect(moved.minY == bubble.maxY + 12 && moved.minX == pill.minX)
        #expect(BubblePlacement.avoiding(pill, obstacle: bubble, within: band) == pill)
    }

    @Test func aPillAboveTheBubbleGoesUnderItWhenTheTopIsFull() {
        let high = CGRect(x: 170, y: 520, width: 250, height: 250)
        let top = CGRect(x: 125, y: 700, width: 200, height: 60)
        let moved = BubblePlacement.avoiding(top, obstacle: high, within: frame.insetBy(dx: 16, dy: 0), frame: frame)
        #expect(moved.maxY == high.minY - 12)
    }
}
