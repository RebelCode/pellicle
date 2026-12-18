import CoreGraphics
import Foundation

public enum Arrangement: Sendable, CaseIterable {
    case front, forward, backward, back
}

extension AnnotationItem {
    /// A copy with its own identity, moved by delta.
    public func duplicate(offsetBy delta: CGVector = .zero) -> AnnotationItem {
        var copy = self
        copy.id = UUID()
        copy.offset(by: delta)
        return copy
    }
}

extension AnnotationDocument {
    /// The items with the given ids, in stacking order.
    public func items(withIDs ids: Set<UUID>) -> [AnnotationItem] {
        items.filter { ids.contains($0.id) }
    }

    /// Appends copies on top of the stack, keeping their order, and returns the new ids.
    @discardableResult
    public mutating func insertCopies(of source: [AnnotationItem], offsetBy delta: CGVector) -> [UUID] {
        let copies = source.map { $0.duplicate(offsetBy: delta) }
        items.append(contentsOf: copies)
        return copies.map(\.id)
    }

    @discardableResult
    public mutating func duplicate(_ ids: Set<UUID>, offsetBy delta: CGVector) -> [UUID] {
        insertCopies(of: items(withIDs: ids), offsetBy: delta)
    }

    public mutating func move(_ ids: Set<UUID>, by delta: CGVector) {
        for index in items.indices where ids.contains(items[index].id) {
            items[index].offset(by: delta)
        }
    }

    public mutating func remove(_ ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) }
    }

    /// Ids of the items whose area meets rect, in stacking order.
    public func ids(intersecting rect: CGRect) -> [UUID] {
        items.filter { AnnotationRenderer.bounds(of: $0).intersects(rect) }.map(\.id)
    }

    /// Where pasted items go: shifted by step while that keeps them on the visible image, otherwise centred on it.
    public func pasteOffset(for source: [AnnotationItem], step: CGVector) -> CGVector {
        guard let first = source.first else { return step }
        let area = source.dropFirst().reduce(AnnotationRenderer.bounds(of: first)) { $0.union(AnnotationRenderer.bounds(of: $1)) }
        let visible = visibleRect
        let moved = area.offsetBy(dx: step.dx, dy: step.dy)
        let overlap = moved.intersection(visible)
        if !overlap.isNull, overlap.width * overlap.height >= min(moved.width * moved.height, visible.width * visible.height) * 0.5 {
            return step
        }
        return CGVector(dx: visible.midX - area.midX, dy: visible.midY - area.midY)
    }

    /// Restacks the items. Counters keep their order among themselves, so their numbers never change.
    public mutating func arrange(_ ids: Set<UUID>, _ arrangement: Arrangement) {
        var result = items
        switch arrangement {
        case .front:
            result = items.filter { !ids.contains($0.id) } + items.filter { ids.contains($0.id) }
        case .back:
            result = items.filter { ids.contains($0.id) } + items.filter { !ids.contains($0.id) }
        case .forward:
            for index in stride(from: result.count - 2, through: 0, by: -1)
            where ids.contains(result[index].id) && !ids.contains(result[index + 1].id) {
                result.swapAt(index, index + 1)
            }
        case .backward:
            for index in result.indices.dropFirst()
            where ids.contains(result[index].id) && !ids.contains(result[index - 1].id) {
                result.swapAt(index, index - 1)
            }
        }
        var counters = items.filter { $0.kind == .counter }.makeIterator()
        for index in result.indices where result[index].kind == .counter {
            if let counter = counters.next() { result[index] = counter }
        }
        items = result
    }
}
