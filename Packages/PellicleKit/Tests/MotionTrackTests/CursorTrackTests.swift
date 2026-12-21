import CoreGraphics
import Foundation
import Testing
@testable import MotionTrack

@Suite struct CursorLogTests {
    @Test func mapsHostTimesOntoTheRecordingAndDropsPausedSamples() {
        var log = CursorLog()
        for step in 0..<10 { log.add(hostTime: 100 + Double(step) * 0.1, x: Double(step) / 10, y: 0.5) }
        log.click(hostTime: 100.25, x: 0.25, y: 0.5)
        log.click(hostTime: 100.55, x: 0.55, y: 0.5)
        // Recording starts at 100, paused from 100.4 to 100.6.
        let timeline: (Double) -> Double? = { host in
            if host < 100 { return nil }
            if host < 100.4 { return host - 100 }
            if host < 100.6 { return nil }
            return host - 100 - 0.2
        }
        let track = log.track(areaWidth: 800, areaHeight: 500, cursorShown: true, timeline: timeline)
        #expect(track.times.count == 8)
        #expect(track.times.first == 0)
        #expect(abs(track.times[4] - 0.4) < 1e-9)
        #expect(track.clicks.count == 1)
        #expect(abs(track.clicks[0].time - 0.25) < 1e-9)
        #expect(track.isConsistent)
    }

    @Test func ignoresSamplesThatGoBackInTime() {
        var log = CursorLog()
        log.add(hostTime: 2, x: 0.1, y: 0.1)
        log.add(hostTime: 1, x: 0.2, y: 0.2)
        log.add(hostTime: .nan, x: 0.2, y: 0.2)
        #expect(log.sampleCount == 1)
    }

    @Test func resetKeepsShapes() {
        var log = CursorLog()
        let arrow = CursorShape(png: Data([1, 2, 3]), width: 17, height: 23, hotX: 4, hotY: 4)
        #expect(log.index(of: arrow) == 0)
        #expect(log.index(of: arrow) == 0)
        log.add(hostTime: 1, x: 0, y: 0, shape: 0)
        log.reset()
        #expect(log.sampleCount == 0)
        #expect(log.shapes.count == 1)
    }

    @Test func roundTripsThroughJSON() throws {
        var log = CursorLog()
        log.add(hostTime: 0, x: 0.123456789, y: 0.5)
        log.add(hostTime: 0.5, x: 0.3, y: 0.6)
        log.click(hostTime: 0.5, x: 0.3, y: 0.6)
        let track = log.track(areaWidth: 100, areaHeight: 50, cursorShown: false) { $0 }
        let decoded = try #require(CursorTrack.decode(try track.encoded()))
        #expect(decoded == track)
        #expect(decoded.xs[0] == 0.1235)
        #expect(!decoded.cursorShown)
    }

    @Test func rejectsDamagedAndNewerFiles() throws {
        var track = CursorTrack(areaWidth: 10, areaHeight: 10, times: [0, 1], xs: [0, 1], ys: [0, 1])
        track.xs = [0]
        #expect(CursorTrack.decode(try track.encoded()) == nil)
        var newer = CursorTrack(areaWidth: 10, areaHeight: 10)
        newer.version = CursorTrack.currentVersion + 1
        #expect(CursorTrack.decode(try newer.encoded()) == nil)
        #expect(CursorTrack.decode(Data("not json".utf8)) == nil)
    }
}

@Suite struct CursorPathTests {
    private func zigzag() -> CursorTrack {
        // Jitters up and down by 2% every sample while drifting right.
        let times = (0..<120).map { Double($0) / 60 }
        return CursorTrack(
            areaWidth: 100, areaHeight: 100, times: times, xs: times.map { $0 / 2 },
            ys: times.indices.map { 0.5 + ($0 % 2 == 0 ? 0.02 : -0.02) }
        )
    }

    @Test func rawPathFollowsTheSamples() throws {
        let path = CursorPath(track: zigzag(), smoothTime: 0)
        let point = try #require(path.position(at: 1.0 / 60))
        #expect(abs(point.y - 0.48) < 1e-6)
    }

    @Test func smoothingRemovesJitterWithoutLagging() throws {
        let track = zigzag()
        let path = CursorPath(track: track, smoothTime: 0.12)
        var worstJitter = 0.0
        for step in 20..<100 {
            let y = Double(try #require(path.position(at: Double(step) / 60)).y)
            worstJitter = max(worstJitter, abs(y - 0.5))
        }
        #expect(worstJitter < 0.004)
        // A forward-and-back spring has no lag: mid-track x sits on the drift line.
        let mid = try #require(path.position(at: 1))
        #expect(abs(Double(mid.x) - 0.5) < 0.01)
    }

    @Test func clicksPullThePathOntoTheRealPosition() throws {
        var track = CursorTrack(areaWidth: 100, areaHeight: 100, times: [0, 0.5, 0.51, 1.5], xs: [0.1, 0.1, 0.9, 0.9], ys: [0.5, 0.5, 0.5, 0.5])
        track.clicks = [CursorClick(time: 0.5, x: 0.1, y: 0.5)]
        let pulled = try #require(CursorPath(track: track, smoothTime: 0.2).position(at: 0.5))
        track.clicks = []
        let free = try #require(CursorPath(track: track, smoothTime: 0.2).position(at: 0.5))
        #expect(abs(Double(pulled.x) - 0.1) < 0.01)
        #expect(abs(Double(free.x) - 0.1) > 0.05)
    }

    @Test func holdsTheEndsAndHandlesEmptyTracks() {
        let path = CursorPath(track: zigzag(), smoothTime: 0)
        #expect(path.position(at: -5) == path.position(at: 0))
        #expect(path.position(at: 99) == path.position(at: path.end))
        #expect(CursorPath(track: CursorTrack(areaWidth: 1, areaHeight: 1), smoothTime: 0.1).position(at: 0) == nil)
    }

    @Test func reportsTheShapeAtATime() {
        let track = CursorTrack(areaWidth: 1, areaHeight: 1, times: [0, 1], xs: [0, 0], ys: [0, 0], shapeIndices: [0, 1])
        let path = CursorPath(track: track, smoothTime: 0)
        #expect(path.shape(at: 0.2) == 0)
        #expect(path.shape(at: 1) == 1)
    }
}
