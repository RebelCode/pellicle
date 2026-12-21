import Testing
import Utilities

struct ScrollCaptureKeysTests {
    @Test func returnStartsThenFinishes() {
        #expect(ScrollCaptureCommand(key: .confirm, stage: .ready) == .start)
        #expect(ScrollCaptureCommand(key: .confirm, stage: .capturing) == .done)
        #expect(ScrollCaptureCommand(key: .confirm, stage: .autoScrolling) == .done)
    }

    @Test func escapeCancelsUntilSaving() {
        #expect(ScrollCaptureCommand(key: .cancel, stage: .ready) == .cancel)
        #expect(ScrollCaptureCommand(key: .cancel, stage: .capturing) == .cancel)
        #expect(ScrollCaptureCommand(key: .cancel, stage: .autoScrolling) == .cancel)
        #expect(ScrollCaptureCommand(key: .cancel, stage: .finishing) == nil)
        #expect(ScrollCaptureCommand(key: .confirm, stage: .finishing) == nil)
    }
}
