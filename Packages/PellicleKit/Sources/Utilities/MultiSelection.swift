/// A Finder-style selection over an ordered list: click selects one, Command-click toggles, Shift-click and
/// Shift-arrow select the run from the anchor. The cursor is the item the keyboard moves from and opens.
public struct MultiSelection<ID: Hashable>: Equatable {
    public enum Click: Sendable {
        case plain
        case toggle
        case extend
    }

    public private(set) var selected: Set<ID> = []
    public private(set) var anchor: ID?
    public private(set) var cursor: ID?

    public init() {}

    public var isEmpty: Bool { selected.isEmpty }
    public var count: Int { selected.count }

    public func contains(_ id: ID) -> Bool { selected.contains(id) }

    public mutating func click(_ id: ID, _ kind: Click, order: [ID]) {
        switch kind {
        case .plain:
            selectOnly(id)
        case .toggle:
            if selected.remove(id) == nil {
                selected.insert(id)
                cursor = id
            } else if cursor == id {
                cursor = order.first { selected.contains($0) }
            }
            anchor = id
        case .extend:
            extend(to: id, order: order)
        }
    }

    /// Moves the cursor to id; extending selects the run from the anchor, otherwise id alone.
    public mutating func move(to id: ID, extending: Bool, order: [ID]) {
        extending ? extend(to: id, order: order) : selectOnly(id)
    }

    public mutating func selectAll(_ order: [ID]) {
        selected = Set(order)
        if let cursor, selected.contains(cursor) { return }
        cursor = order.first
        anchor = order.first
    }

    public mutating func clear() {
        selected = []
        anchor = nil
        cursor = nil
    }

    /// Drops items that are no longer listed, such as after a search or a delete.
    public mutating func keep(only order: [ID]) {
        let listed = Set(order)
        selected.formIntersection(listed)
        if let anchor, !listed.contains(anchor) { self.anchor = nil }
        if let cursor, !listed.contains(cursor) { self.cursor = order.first { selected.contains($0) } }
    }

    /// The selected items in list order.
    public func ordered(_ order: [ID]) -> [ID] {
        order.filter { selected.contains($0) }
    }

    /// What a context menu opened on id acts on: the whole selection when id is part of it, otherwise id alone.
    public func targets(forMenuOn id: ID, order: [ID]) -> [ID] {
        selected.contains(id) ? ordered(order) : [id]
    }

    private mutating func selectOnly(_ id: ID) {
        selected = [id]
        anchor = id
        cursor = id
    }

    private mutating func extend(to id: ID, order: [ID]) {
        guard let anchor, let from = order.firstIndex(of: anchor), let to = order.firstIndex(of: id) else {
            return selectOnly(id)
        }
        selected = Set(order[min(from, to)...max(from, to)])
        cursor = id
    }
}
