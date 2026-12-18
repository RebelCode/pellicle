import Foundation
import Testing
@testable import Recording

@Suite struct RecordingClockTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)

    @Test func countsRunningTime() {
        var clock = RecordingClock()
        clock.run(at: start)
        #expect(clock.isRunning)
        #expect(clock.elapsed(at: start.addingTimeInterval(4.5)) == 4.5)
    }

    @Test func leavesOutPauses() {
        var clock = RecordingClock()
        clock.run(at: start)
        clock.pause(at: start.addingTimeInterval(3))
        #expect(!clock.isRunning)
        #expect(clock.elapsed(at: start.addingTimeInterval(60)) == 3)
        clock.run(at: start.addingTimeInterval(10))
        #expect(clock.elapsed(at: start.addingTimeInterval(12)) == 5)
    }

    @Test func repeatedCallsDoNotDoubleCount() {
        var clock = RecordingClock()
        clock.run(at: start)
        clock.run(at: start.addingTimeInterval(2))
        clock.pause(at: start.addingTimeInterval(4))
        clock.pause(at: start.addingTimeInterval(8))
        #expect(clock.elapsed(at: start.addingTimeInterval(9)) == 4)
    }

    @Test func neverRunsBackwards() {
        var clock = RecordingClock()
        clock.run(at: start)
        #expect(clock.elapsed(at: start.addingTimeInterval(-5)) == 0)
    }

    @Test func formatsLikeAStopwatch() {
        #expect(RecordingClock.format(0) == "0:00")
        #expect(RecordingClock.format(7.9) == "0:07")
        #expect(RecordingClock.format(754) == "12:34")
        #expect(RecordingClock.format(3723) == "1:02:03")
        #expect(RecordingClock.format(-3) == "0:00")
    }
}
