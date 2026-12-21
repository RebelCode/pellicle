import Foundation
import Testing
@testable import MotionTrack

/// A sidecar is a file on disk anyone can edit, so every value in it is checked before anything is sized from it.
@Suite struct SidecarSafetyTests {
    private func track(times: [Double], xs: [Double]? = nil, ys: [Double]? = nil, clicks: [CursorClick] = []) -> CursorTrack {
        CursorTrack(
            areaWidth: 800, areaHeight: 500, times: times, xs: xs ?? times.map { _ in 0.5 }, ys: ys ?? times.map { _ in 0.5 }, clicks: clicks
        )
    }

    @Test func rejectsValuesThatArentFinite() {
        #expect(!track(times: [0, .nan]).isConsistent)
        #expect(!track(times: [0, .infinity]).isConsistent)
        #expect(!track(times: [0, 1], xs: [0, .infinity]).isConsistent)
        #expect(!track(times: [0, 1], ys: [.nan, 0]).isConsistent)
        #expect(!track(times: [0, 1], clicks: [CursorClick(time: .nan, x: 0.5, y: 0.5)]).isConsistent)
        #expect(!track(times: [0, 1], clicks: [CursorClick(time: 0.5, x: .infinity, y: 0.5)]).isConsistent)
        #expect(!CursorTrack(areaWidth: .infinity, areaHeight: 500, times: [0], xs: [0], ys: [0]).isConsistent)
    }

    @Test func rejectsTimesOutsideADay() {
        #expect(!track(times: [0, 1e308]).isConsistent)
        #expect(!track(times: [-1, 0]).isConsistent)
        #expect(!track(times: [0, 1], clicks: [CursorClick(time: -0.5, x: 0.5, y: 0.5)]).isConsistent)
        #expect(!track(times: [0, 1], clicks: [CursorClick(time: 1e308, x: 0.5, y: 0.5)]).isConsistent)
        #expect(!track(times: [0, 90_000]).isConsistent)
        #expect(track(times: [0, 80_000]).isConsistent)
    }

    @Test func rejectsCoordinatesFarOutsideTheArea() {
        #expect(!track(times: [0, 1], xs: [0, 1e308]).isConsistent)
        #expect(track(times: [0, 1], xs: [-1.5, 2.5]).isConsistent)
    }

    @Test func rejectsShapeIndicesThatPointNowhere() {
        var bad = track(times: [0, 1])
        bad.shapeIndices = [0, 5]
        #expect(!bad.isConsistent)
    }

    @Test func craftedFilesFallBackToNoTrack() {
        let huge = #"{"areaHeight":500,"areaWidth":800,"clicks":[],"cursorShown":true,"shapeIndices":[-1,-1],"shapes":[],"times":[0,1e308],"version":1,"xs":[0,0],"ys":[0,0]}"#
        #expect(CursorTrack.decode(Data(huge.utf8)) == nil)
        let negative = #"{"areaHeight":500,"areaWidth":800,"clicks":[{"time":-5,"x":0,"y":0}],"cursorShown":true,"shapeIndices":[-1],"shapes":[],"times":[0],"version":1,"xs":[0],"ys":[0]}"#
        #expect(CursorTrack.decode(Data(negative.utf8)) == nil)
        let fine = #"{"areaHeight":500,"areaWidth":800,"clicks":[{"time":0.5,"x":0,"y":0}],"cursorShown":true,"shapeIndices":[-1],"shapes":[],"times":[0],"version":1,"xs":[0],"ys":[0]}"#
        #expect(CursorTrack.decode(Data(fine.utf8)) != nil)
    }

    @Test func pathSurvivesAHugeSpan() {
        let path = CursorPath(track: track(times: [0, 1e308]), smoothTime: 0.12)
        #expect(path.end.isFinite)
    }

    @Test func pathSurvivesAClickThatIsntATime() {
        let path = CursorPath(track: track(times: [0, 1], clicks: [CursorClick(time: .nan, x: 0, y: 0), CursorClick(time: 1e308, x: 0, y: 0)]), smoothTime: 0.12)
        #expect(path.position(at: 0.5) != nil)
    }

    @Test func longTracksKeepABoundedGrid() {
        let path = CursorPath(track: track(times: [0, 10_000_000]), smoothTime: 0.12)
        #expect(path.count <= CursorPath.maxCount)
        #expect(path.rate < CursorPath.rate)
        #expect(abs(path.end - 10_000_000) < 10)
        let hour = CursorPath(track: track(times: [0, 3_600]), smoothTime: 0)
        #expect(hour.rate == CursorPath.rate)
    }

    @Test func pathIgnoresArraysThatDisagree() {
        var bad = track(times: [0, 1, 2])
        bad.shapeIndices = [0]
        #expect(CursorPath(track: bad, smoothTime: 0).isEmpty)
        bad = track(times: [0, 1, 2])
        bad.xs = [0]
        #expect(CursorPath(track: bad, smoothTime: 0).isEmpty)
    }

    @Test func capsSampleAndClickCounts() {
        var limits = CursorTrack.Limits.standard
        limits.maxSamples = 3
        limits.maxClicks = 1
        #expect(track(times: [0, 1, 2]).isValid(within: limits))
        #expect(!track(times: [0, 1, 2, 3]).isValid(within: limits))
        let clicks = [CursorClick(time: 0, x: 0, y: 0), CursorClick(time: 1, x: 0, y: 0)]
        #expect(!track(times: [0, 1], clicks: clicks).isValid(within: limits))
        #expect(CursorTrack.Limits.standard.maxSamples == 86_400 * 120)
    }

    @Test func rejectsOutlandishShapes() {
        var bad = track(times: [0])
        bad.shapes = [CursorShape(png: Data(), width: 1e308, height: 20, hotX: 0, hotY: 0)]
        #expect(!bad.isConsistent)
        bad.shapes = [CursorShape(png: Data(), width: 20, height: 20, hotX: .nan, hotY: 0)]
        #expect(!bad.isConsistent)
        bad.shapes = [CursorShape(png: Data(count: (1 << 20) + 1), width: 20, height: 20, hotX: 0, hotY: 0)]
        #expect(!bad.isConsistent)
        bad.shapes = [CursorShape(png: Data(), width: 17, height: 23, hotX: 4, hotY: 4)]
        #expect(bad.isConsistent)
    }

    @Test func fitsOnlyTheRecordingItCameWith() {
        let fine = track(times: [0, 4.98], clicks: [CursorClick(time: 2, x: 0.5, y: 0.5)])
        #expect(fine.fits(duration: 5))
        #expect(!fine.fits(duration: 2))
        #expect(!track(times: [0, 1], clicks: [CursorClick(time: 60, x: 0, y: 0)]).fits(duration: 5))
        #expect(!fine.fits(duration: .nan))
        #expect(!fine.fits(duration: .infinity))
    }

    @Test func refusesOversizedFiles() {
        #expect(CursorTrack.decode(Data(count: CursorTrack.maxFileBytes + 1)) == nil)
    }

    @Test func styleFromDiskStaysInRange() {
        #expect(CursorStyle(size: 2).isValid)
        #expect(!CursorStyle(size: .nan).isValid)
        #expect(!CursorStyle(size: 1e308).isValid)
        #expect(!CursorStyle(size: -1).isValid)
    }

    @Test func lookupsSurviveTimesThatArentFinite() {
        let path = CursorPath(track: track(times: [0, 1]), smoothTime: 0)
        #expect(path.position(at: .nan) == path.position(at: 0))
        #expect(path.shape(at: .nan) == -1)
        #expect(path.position(at: .infinity) == path.position(at: 1))
        #expect(path.position(at: -1e308) == path.position(at: 0))
    }
}
