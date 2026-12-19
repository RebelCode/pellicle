import CoreMedia
import Testing
@testable import Recording

private func t(_ seconds: Double) -> CMTime {
    CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
}

private func seconds(_ time: CMTime?) -> Double? {
    time.map { ($0.seconds * 1_000).rounded() / 1_000 }
}

@Suite struct PauseTimelineTests {
    @Test func startsAtZero() {
        var timeline = PauseTimeline()
        timeline.begin(at: t(100))
        #expect(seconds(timeline.map(t(100))) == 0)
        #expect(seconds(timeline.map(t(101.5))) == 1.5)
    }

    @Test func dropsEverythingBeforeTheStart() {
        var timeline = PauseTimeline()
        #expect(timeline.map(t(5)) == nil)
        timeline.begin(at: t(100))
        #expect(timeline.map(t(99.99)) == nil)
    }

    @Test func dropsSamplesStampedWhilePaused() {
        var timeline = PauseTimeline()
        timeline.begin(at: t(100))
        timeline.pause(at: t(102))
        #expect(timeline.isPaused)
        #expect(seconds(timeline.map(t(101.9))) == 1.9)
        #expect(timeline.map(t(102)) == nil)
        #expect(timeline.map(t(104)) == nil)
        timeline.resume(at: t(105))
        #expect(!timeline.isPaused)
        // Late arrivals from inside the pause stay out after resuming.
        #expect(timeline.map(t(103)) == nil)
        #expect(timeline.map(t(104.999)) == nil)
    }

    @Test func closesThePauseGap() {
        var timeline = PauseTimeline()
        timeline.begin(at: t(100))
        timeline.pause(at: t(102))
        timeline.resume(at: t(105))
        #expect(seconds(timeline.map(t(105))) == 2)
        #expect(seconds(timeline.map(t(106.25))) == 3.25)
        timeline.pause(at: t(107))
        timeline.resume(at: t(120))
        #expect(seconds(timeline.map(t(121))) == 5)
    }

    @Test func mapsInOrderAcrossPauses() throws {
        var timeline = PauseTimeline()
        timeline.begin(at: t(10))
        timeline.pause(at: t(11))
        timeline.resume(at: t(14))
        timeline.pause(at: t(15))
        timeline.resume(at: t(30))
        let frames = stride(from: 10.0, to: 32, by: 1.0 / 30).map(t)
        let mapped = frames.compactMap { timeline.map($0) }.map(\.seconds)
        #expect(mapped.count > 100)
        let steps = zip(mapped.dropFirst(), mapped).map { $0 - $1 }
        #expect(steps.allSatisfy { $0 > 0 && $0 < 1.5 / 30 }, "largest step \(steps.max() ?? 0)")
        #expect(abs((mapped.last ?? 0) - 4) < 1.0 / 30 + 0.001)
    }

    @Test func repeatedPauseOrResumeChangesNothing() {
        var timeline = PauseTimeline()
        timeline.begin(at: t(0))
        timeline.resume(at: t(1))
        timeline.pause(at: t(2))
        timeline.pause(at: t(3))
        timeline.resume(at: t(4))
        timeline.resume(at: t(9))
        #expect(seconds(timeline.map(t(5))) == 3)
    }

    @Test func pauseBeforeTheFirstFrameHoldsUntilResume() {
        var timeline = PauseTimeline()
        timeline.pause(at: t(1))
        #expect(timeline.isPaused)
        timeline.begin(at: t(2))
        #expect(timeline.isPaused)
        #expect(timeline.map(t(2)) == nil)
        #expect(timeline.map(t(4)) == nil)
        #expect(timeline.duration(at: t(4)) == .zero)
        timeline.resume(at: t(5))
        #expect(!timeline.isPaused)
        #expect(seconds(timeline.map(t(5))) == 0)
        #expect(seconds(timeline.map(t(6.5))) == 1.5)
    }

    @Test func resumeBeforeTheFirstFrameCancelsThePendingPause() {
        var timeline = PauseTimeline()
        timeline.pause(at: t(1))
        timeline.resume(at: t(1.5))
        #expect(!timeline.isPaused)
        timeline.begin(at: t(2))
        #expect(!timeline.isPaused)
        #expect(seconds(timeline.map(t(3))) == 1)
    }

    @Test func durationLeavesOutPauses() {
        var timeline = PauseTimeline()
        #expect(timeline.duration(at: t(50)) == .zero)
        timeline.begin(at: t(10))
        timeline.pause(at: t(12))
        #expect(seconds(timeline.duration(at: t(40))) == 2)
        timeline.resume(at: t(20))
        #expect(seconds(timeline.duration(at: t(21.5))) == 3.5)
        #expect(seconds(timeline.duration(at: t(15))) == 2)
    }
}
