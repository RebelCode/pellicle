import Testing
@testable import Annotation

@Suite struct UndoHistoryTests {
    @Test func undoAndRedoWalkTheSnapshots() {
        var history = UndoHistory<Int>()
        history.checkpoint(0)
        history.checkpoint(1)
        #expect(history.undo(from: 2) == 1)
        #expect(history.undo(from: 1) == 0)
        #expect(history.undo(from: 0) == nil)
        #expect(history.redo(from: 0) == 1)
        #expect(history.redo(from: 1) == 2)
        #expect(!history.canRedo)
    }

    @Test func aNoOpCheckpointKeepsRedo() {
        var history = UndoHistory<Int>()
        history.checkpoint(0)
        #expect(history.undo(from: 1) == 0)
        #expect(history.canRedo)

        history.checkpoint(0)
        history.discardCheckpointIfUnchanged(0)

        #expect(history.redoStack == [1])
        #expect(!history.canUndo)
        #expect(history.redo(from: 0) == 1)
    }

    @Test func aRealChangeStillClearsRedo() {
        var history = UndoHistory<Int>()
        history.checkpoint(0)
        _ = history.undo(from: 1)
        history.checkpoint(0)
        history.discardCheckpointIfUnchanged(5)
        #expect(!history.canRedo)
        #expect(history.undoStack == [0])
    }

    @Test func undoAndRedoEndACoalescingRun() {
        var history = UndoHistory<Int>()
        history.checkpoint(0)
        history.beginCoalescing("color")
        #expect(history.coalescingKey == "color")
        _ = history.undo(from: 1)
        #expect(history.coalescingKey == nil)

        history.checkpoint(0)
        history.beginCoalescing("color")
        _ = history.undo(from: 1)
        _ = history.redo(from: 0)
        #expect(history.coalescingKey == nil)
    }

    @Test func checkpointEndsACoalescingRunAndRespectsTheLimit() {
        var history = UndoHistory<Int>(limit: 3)
        history.beginCoalescing("color")
        for value in 0..<5 { history.checkpoint(value) }
        #expect(history.coalescingKey == nil)
        #expect(history.undoStack == [2, 3, 4])
    }
}
