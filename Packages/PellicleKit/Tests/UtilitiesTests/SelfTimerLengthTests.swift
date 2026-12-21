import Testing
@testable import Utilities

struct SelfTimerLengthTests {
    @Test func clampsToOneThroughNinetyNine() {
        #expect(SelfTimer.clamped(0) == 1)
        #expect(SelfTimer.clamped(-4) == 1)
        #expect(SelfTimer.clamped(42) == 42)
        #expect(SelfTimer.clamped(250) == 99)
    }

    @Test func aCustomLengthJoinsThePresetsInOrder() {
        #expect(SelfTimer.choices(including: 7) == [3, 5, 7, 10])
        #expect(SelfTimer.choices(including: 1) == [1, 3, 5, 10])
        #expect(SelfTimer.choices(including: 45) == [3, 5, 10, 45])
        #expect(SelfTimer.choices(including: 5) == SelfTimer.choices)
        #expect(SelfTimer.choices(including: 0) == SelfTimer.choices)
        #expect(SelfTimer.choices(including: 120) == SelfTimer.choices)
    }

    @Test func theCycleStopsAtTheCustomLength() {
        var seen: [Int] = []
        var seconds = 0
        repeat {
            seconds = SelfTimer.next(after: seconds, including: 45)
            seen.append(seconds)
        } while seconds != 0 && seen.count < 10
        #expect(seen == [3, 5, 10, 45, 0])
        #expect(SelfTimer.next(after: 7, including: 7) == 10)
        #expect(SelfTimer.next(after: 8, including: 7) == 0)
    }
}
