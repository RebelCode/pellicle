/// Undo and redo stacks of whole snapshots, with support for folding a run of live changes into one step.
public struct UndoHistory<Snapshot: Equatable> {
    public private(set) var undoStack: [Snapshot] = []
    public private(set) var redoStack: [Snapshot] = []
    /// The run of changes the last checkpoint covers, such as dragging in the colour panel.
    public private(set) var coalescingKey: String?
    private var redoBeforeCheckpoint: [Snapshot]?
    private let limit: Int

    public init(limit: Int = 200) {
        self.limit = limit
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Call before a change. Redo is set aside rather than lost, in case the change turns out to be a no-op.
    public mutating func checkpoint(_ current: Snapshot) {
        coalescingKey = nil
        undoStack.append(current)
        if undoStack.count > limit { undoStack.removeFirst() }
        redoBeforeCheckpoint = redoStack
        redoStack.removeAll()
    }

    /// Drops the last checkpoint and brings redo back when nothing changed since it was taken.
    public mutating func discardCheckpointIfUnchanged(_ current: Snapshot) {
        guard undoStack.last == current else { return }
        undoStack.removeLast()
        if let redoBeforeCheckpoint { redoStack = redoBeforeCheckpoint }
        redoBeforeCheckpoint = nil
    }

    public mutating func undo(from current: Snapshot) -> Snapshot? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        resetAfterStep()
        return previous
    }

    public mutating func redo(from current: Snapshot) -> Snapshot? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        resetAfterStep()
        return next
    }

    /// Marks the last checkpoint as the start of a run under key; later changes with the same key need no checkpoint.
    public mutating func beginCoalescing(_ key: String) {
        coalescingKey = key
    }

    public mutating func endCoalescing() {
        coalescingKey = nil
    }

    private mutating func resetAfterStep() {
        coalescingKey = nil
        redoBeforeCheckpoint = nil
    }
}
