import Testing
@testable import Stitching

struct AutoScrollPlannerTests {
    @Test func scrollsDownJustOverHalfTheAreaAndKeepsGoingWhileFramesFit() {
        var planner = AutoScrollPlanner(viewport: 400, 600)
        #expect(planner.start() == .scroll(axis: .vertical, points: 330, settle: AutoScrollPlanner.settle))
        let step = planner.next(after: .appended(offset: 660), length: 1860, limit: 20_000, stitcherAxis: .vertical)
        #expect(step == .scroll(axis: .vertical, points: 330, settle: AutoScrollPlanner.settle))
    }

    @Test func waitsForLazyContentOnceThenStopsAtTheEnd() {
        var planner = AutoScrollPlanner(viewport: 400, 600)
        _ = planner.start()
        _ = planner.next(after: .appended(offset: 660), length: 1860, limit: 20_000, stitcherAxis: .vertical)
        #expect(planner.next(after: .duplicate, length: 1860, limit: 20_000, stitcherAxis: .vertical)
            == .scroll(axis: .vertical, points: 330, settle: AutoScrollPlanner.loadingWait))
        #expect(planner.next(after: .duplicate, length: 1860, limit: 20_000, stitcherAxis: .vertical) == .stop(.reachedEnd))
    }

    @Test func loadedContentResetsTheEndCheck() {
        var planner = AutoScrollPlanner(viewport: 400, 600)
        _ = planner.start()
        _ = planner.next(after: .appended(offset: 660), length: 1860, limit: 20_000, stitcherAxis: .vertical)
        _ = planner.next(after: .duplicate, length: 1860, limit: 20_000, stitcherAxis: .vertical)
        _ = planner.next(after: .appended(offset: 400), length: 2260, limit: 20_000, stitcherAxis: .vertical)
        #expect(planner.next(after: .duplicate, length: 2260, limit: 20_000, stitcherAxis: .vertical)
            == .scroll(axis: .vertical, points: 330, settle: AutoScrollPlanner.loadingWait))
    }

    @Test func triesSidewaysWhenNothingMovesDownThenGivesUp() {
        var planner = AutoScrollPlanner(viewport: 800, 300)
        _ = planner.start()
        _ = planner.next(after: .duplicate, length: 600, limit: 20_000, stitcherAxis: nil)
        #expect(planner.next(after: .duplicate, length: 600, limit: 20_000, stitcherAxis: nil)
            == .scroll(axis: .horizontal, points: 440, settle: AutoScrollPlanner.settle))
        #expect(planner.currentAxis == .horizontal)
        _ = planner.next(after: .duplicate, length: 600, limit: 20_000, stitcherAxis: nil)
        #expect(planner.next(after: .duplicate, length: 600, limit: 20_000, stitcherAxis: nil) == .stop(.noProgress))
    }

    @Test func followsTheDirectionTheStitcherFound() {
        var planner = AutoScrollPlanner(viewport: 800, 300)
        _ = planner.start()
        let step = planner.next(after: .appended(offset: 300), length: 1900, limit: 20_000, stitcherAxis: .horizontal)
        #expect(step == .scroll(axis: .horizontal, points: 440, settle: AutoScrollPlanner.settle))
    }

    @Test func aKnownDirectionIsNeverSwapped() {
        var planner = AutoScrollPlanner(viewport: 800, 300, axis: .vertical)
        _ = planner.start()
        _ = planner.next(after: .duplicate, length: 600, limit: 20_000, stitcherAxis: .vertical)
        #expect(planner.next(after: .duplicate, length: 600, limit: 20_000, stitcherAxis: .vertical) == .stop(.noProgress))
    }

    @Test func backsUpHalfWayAfterALostFrameAndTakesSmallerSteps() {
        var planner = AutoScrollPlanner(viewport: 400, 600)
        _ = planner.start()
        _ = planner.next(after: .appended(offset: 660), length: 1860, limit: 20_000, stitcherAxis: .vertical)
        #expect(planner.next(after: .noMatch, length: 1860, limit: 20_000, stitcherAxis: .vertical)
            == .scroll(axis: .vertical, points: -165, settle: AutoScrollPlanner.settle))
        #expect(planner.next(after: .ambiguous, length: 1860, limit: 20_000, stitcherAxis: .vertical)
            == .scroll(axis: .vertical, points: -83, settle: AutoScrollPlanner.settle))
        #expect(planner.next(after: .appended(offset: 160), length: 2020, limit: 20_000, stitcherAxis: .vertical)
            == .scroll(axis: .vertical, points: 83, settle: AutoScrollPlanner.settle))
    }

    @Test func givesUpWhenFramesKeepGettingLost() {
        var planner = AutoScrollPlanner(viewport: 400, 600)
        _ = planner.start()
        var last = AutoScrollPlanner.Step.stop(.reachedEnd)
        for _ in 0..<4 {
            last = planner.next(after: .noMatch, length: 600, limit: 20_000, stitcherAxis: nil)
            if case .stop = last { break }
        }
        #expect(last == .stop(.lostTrack))
    }

    @Test func stopsAtTheLengthLimit() {
        var planner = AutoScrollPlanner(viewport: 400, 600)
        _ = planner.start()
        #expect(planner.next(after: .appended(offset: 600), length: 20_100, limit: 20_000, stitcherAxis: .vertical) == .stop(.limit))
    }

    @Test func tinyAreasStillMoveAUsefulDistance() {
        var planner = AutoScrollPlanner(viewport: 50, 30)
        #expect(planner.start() == .scroll(axis: .vertical, points: 40, settle: AutoScrollPlanner.settle))
    }
}
