import Testing
@testable import GIF

@Suite struct FrameGapFillerTests {
    private func fill(_ samples: [Int?]) -> [Int] {
        var filler = FrameGapFiller<Int>()
        return samples.flatMap { filler.next($0) }
    }

    @Test func passesGoodFramesThrough() {
        #expect(fill([1, 2, 3]) == [1, 2, 3])
    }

    @Test func leadingMissesTakeTheFirstGoodFrame() {
        #expect(fill([nil, nil, 7, 8]) == [7, 7, 7, 8])
    }

    @Test func laterMissesRepeatThePreviousFrame() {
        #expect(fill([1, nil, nil, 4, nil]) == [1, 1, 1, 4, 4])
    }

    @Test func allMissesWriteNothing() {
        #expect(fill([nil, nil]).isEmpty)
    }

    @Test func outputLengthMatchesSampleCountOnceAFrameArrives() {
        let samples: [Int?] = [nil, nil, nil, 5, nil, 6, nil]
        #expect(fill(samples).count == samples.count)
    }
}
