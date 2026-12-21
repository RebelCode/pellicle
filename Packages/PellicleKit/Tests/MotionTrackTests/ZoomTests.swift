import CoreGraphics
import Foundation
import Testing
@testable import MotionTrack

@Suite struct ZoomTimelineTests {
    private let still: (Double) -> CGPoint? = { _ in nil }

    @Test func easesInHoldsAndEasesOut() {
        let segment = ZoomSegment(start: 1, end: 4, depth: 2, focus: CGPoint(x: 0.3, y: 0.3))
        #expect(ZoomTimeline.state(at: 0.5, segments: [segment], follow: still) == .none)
        let rising = ZoomTimeline.state(at: 1.3, segments: [segment], follow: still).scale
        #expect(rising > 1 && rising < 2)
        #expect(ZoomTimeline.state(at: 2.5, segments: [segment], follow: still).scale == 2)
        #expect(abs(ZoomTimeline.state(at: 4, segments: [segment], follow: still).scale - 1) < 1e-9)
        // The zoom grows steadily: every step in on the way up is no smaller than the last.
        var previous = 1.0
        for step in 0...12 {
            let scale = ZoomTimeline.state(at: 1 + Double(step) * 0.05, segments: [segment], follow: still).scale
            #expect(scale >= previous - 1e-12)
            previous = scale
        }
    }

    @Test func shortSegmentsStillEaseBothWays() {
        let segment = ZoomSegment(start: 0, end: 0.6, depth: 3, focus: CGPoint(x: 0.5, y: 0.5))
        let peak = ZoomTimeline.state(at: 0.3, segments: [segment], follow: still).scale
        #expect(abs(peak - 3) < 1e-9)
        #expect(ZoomTimeline.state(at: 0.05, segments: [segment], follow: still).scale < 1.2)
    }

    @Test func closeSegmentsPanInsteadOfZoomingOut() {
        let first = ZoomSegment(start: 0, end: 3, depth: 2, focus: CGPoint(x: 0.2, y: 0.2))
        let second = ZoomSegment(start: 3.5, end: 6, depth: 2, focus: CGPoint(x: 0.8, y: 0.8))
        let between = ZoomTimeline.state(at: 3.25, segments: [first, second], follow: still)
        #expect(between.scale == 2)
        #expect(between.centerX > 0.3 && between.centerX < 0.7)
        let far = ZoomSegment(start: 6, end: 8, depth: 2, focus: CGPoint(x: 0.8, y: 0.8))
        #expect(ZoomTimeline.state(at: 4.5, segments: [first, far], follow: still) == .none)
    }

    @Test func followsTheCursorWithoutAFocus() {
        let segment = ZoomSegment(start: 0, end: 4, depth: 2)
        let state = ZoomTimeline.state(at: 2, segments: [segment], follow: { CGPoint(x: $0 / 4, y: 0.4) })
        #expect(state.centerX == 0.5)
        #expect(state.centerY == 0.4)
        let centred = ZoomTimeline.state(at: 2, segments: [segment], follow: still)
        #expect(centred.centerX == 0.5 && centred.centerY == 0.5)
    }

    @Test func cropStaysInsideTheFrame() {
        let corner = ZoomState(scale: 2, centerX: 0.95, centerY: 0.02).cropRect
        #expect(corner == CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5))
        #expect(ZoomState.none.cropRect == CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    @Test func clampsDepth() {
        #expect(ZoomSegment(start: 0, end: 1, depth: 9).depth == ZoomSegment.depthRange.upperBound)
        #expect(ZoomSegment(start: 0, end: 1, depth: 1).depth == ZoomSegment.depthRange.lowerBound)
    }
}

@Suite struct AutoZoomPlannerTests {
    private func click(_ time: Double, _ x: Double, _ y: Double) -> CursorClick {
        CursorClick(time: time, x: x, y: y)
    }

    @Test func groupsNearbyClicksIntoOneSegment() throws {
        let clicks = [click(2, 0.3, 0.3), click(3, 0.32, 0.31), click(3.8, 0.29, 0.35), click(10, 0.8, 0.7)]
        let segments = AutoZoomPlanner.segments(clicks: clicks, duration: 14)
        #expect(segments.count == 2)
        let first = try #require(segments.first)
        #expect(first.start < 2 && first.end > 3.8)
        #expect(first.isAuto)
        #expect(abs(Double(try #require(first.focus).x) - 0.305) < 1e-9)
        #expect(segments[1].start < 10 && segments[1].end > 10)
    }

    @Test func splitsClicksFarApartInPlace() {
        let clicks = [click(2, 0.1, 0.1), click(2.5, 0.9, 0.9)]
        let segments = AutoZoomPlanner.segments(clicks: clicks, duration: 6)
        #expect(segments.count == 2)
        #expect(segments[0].end <= segments[1].start)
    }

    @Test func shallowerZoomKeepsASpreadClusterInView() {
        let clicks = [click(1, 0.3, 0.5), click(1.5, 0.6, 0.5)]
        let segments = AutoZoomPlanner.segments(clicks: clicks, duration: 5, options: .init(depth: 3, radius: 0.3))
        #expect(segments.count == 1)
        #expect(abs(segments[0].depth - 0.7 / 0.3) < 1e-9)
    }

    @Test func staysInsideTheRecording() {
        let segments = AutoZoomPlanner.segments(clicks: [click(0.1, 0.5, 0.5), click(4.9, 0.5, 0.5)], duration: 5)
        #expect(segments.allSatisfy { $0.start >= 0 && $0.end <= 5 })
        #expect(AutoZoomPlanner.segments(clicks: [click(9, 0.5, 0.5), click(1, 1.5, 0.5)], duration: 5).isEmpty)
        #expect(AutoZoomPlanner.segments(clicks: [], duration: 5).isEmpty)
    }

    @Test func usesTheRequestedDepth() {
        let segments = AutoZoomPlanner.segments(clicks: [click(2, 0.5, 0.5)], duration: 5, options: .init(depth: 2.5))
        #expect(segments.first?.depth == 2.5)
    }
}

@Suite struct ZoomEditingTests {
    private func two() -> [ZoomSegment] {
        [ZoomSegment(start: 1, end: 3, depth: 2), ZoomSegment(start: 6, end: 8, depth: 2)]
    }

    @Test func insertsCentredAndFitsTheGap() throws {
        var segments = two()
        let added = try #require(ZoomEditing.insert(into: &segments, at: 4.5, duration: 10, depth: 2))
        #expect(added.start == 3.25 && added.end == 5.75)
        #expect(segments.map(\.start) == [1, 3.25, 6])
        let squeezed = try #require(ZoomEditing.insert(into: &segments, at: 0.5, duration: 10, depth: 2))
        #expect(squeezed.start == 0 && squeezed.end == 1)
        #expect(ZoomEditing.insert(into: &segments, at: 2, duration: 10, depth: 2) == nil)
    }

    @Test func refusesAGapTooSmall() {
        var segments = [ZoomSegment(start: 0, end: 3, depth: 2), ZoomSegment(start: 3.3, end: 5, depth: 2)]
        #expect(ZoomEditing.insert(into: &segments, at: 3.1, duration: 10, depth: 2) == nil)
    }

    @Test func moveStopsAtNeighboursAndEnds() {
        var segments = two()
        let id = segments[0].id
        ZoomEditing.move(id, toStart: 5.5, in: &segments, duration: 10)
        #expect(segments[0].start == 4 && segments[0].end == 6)
        ZoomEditing.move(id, toStart: -3, in: &segments, duration: 10)
        #expect(segments[0].start == 0 && segments[0].end == 2)
        let last = segments[1].id
        ZoomEditing.move(last, toStart: 20, in: &segments, duration: 10)
        #expect(segments[1].end == 10)
    }

    @Test func resizeKeepsAMinimumAndStopsAtNeighbours() {
        var segments = two()
        let id = segments[0].id
        ZoomEditing.setEnd(id, to: 7, in: &segments, duration: 10)
        #expect(segments[0].end == 6)
        ZoomEditing.setStart(id, to: 5.9, in: &segments, duration: 10)
        #expect(segments[0].start == 5.5)
        ZoomEditing.setStart(id, to: -1, in: &segments, duration: 10)
        #expect(segments[0].start == 0)
    }

    @Test func editsMarkASegmentAsTouched() {
        var segments = [ZoomSegment(start: 1, end: 3, depth: 2, isAuto: true)]
        ZoomEditing.setDepth(segments[0].id, to: 3, in: &segments)
        #expect(segments[0].depth == 3 && !segments[0].isAuto)
    }

    @Test func replanningKeepsTouchedSegments() {
        let kept = ZoomSegment(start: 1, end: 3, depth: 2)
        let stale = ZoomSegment(start: 5, end: 7, depth: 2, isAuto: true)
        let planned = [ZoomSegment(start: 2, end: 4, depth: 2, isAuto: true), ZoomSegment(start: 8, end: 9, depth: 2, isAuto: true)]
        let result = ZoomEditing.replaceAuto(in: [kept, stale], with: planned)
        #expect(result.map(\.start) == [1, 8])
    }

    @Test func removesAndFinds() {
        var segments = two()
        #expect(ZoomEditing.segment(at: 7, in: segments)?.id == segments[1].id)
        #expect(ZoomEditing.gap(at: 4, in: segments, duration: 10) == 3...6)
        ZoomEditing.remove(segments[1].id, from: &segments)
        #expect(segments.count == 1)
        #expect(ZoomEditing.gap(at: 4, in: segments, duration: 10) == 3...10)
    }
}
