import CoreGraphics

/// Arrow-key movement through a grid split into sections that each start on a new row, the way History lays
/// out its days. Positions are indexes into all items in order; sections are given by their item counts.
public struct GridNavigation: Sendable, Equatable {
    public enum Direction: Sendable {
        case left, right, up, down
    }

    public let sectionCounts: [Int]
    public let columns: Int

    public init(sectionCounts: [Int], columns: Int) {
        self.sectionCounts = sectionCounts
        self.columns = max(1, columns)
    }

    public var count: Int { sectionCounts.reduce(0, +) }

    /// The column count of an adaptive grid: as many minimum-width items as fit with the spacing between them.
    public static func adaptiveColumns(width: CGFloat, minimumItemWidth: CGFloat, spacing: CGFloat) -> Int {
        guard minimumItemWidth > 0 else { return 1 }
        return max(1, Int(((width + spacing) / (minimumItemWidth + spacing)).rounded(.down)))
    }

    /// Where a key press lands. With nothing selected, any arrow selects the first item. Moving up or down keeps
    /// the column, landing on the last item of a shorter row, and crosses into the next or previous section.
    public func move(from index: Int?, _ direction: Direction) -> Int? {
        guard count > 0 else { return nil }
        guard let index, (0..<count).contains(index) else { return 0 }
        switch direction {
        case .left:
            return max(index - 1, 0)
        case .right:
            return min(index + 1, count - 1)
        case .up, .down:
            let (section, offset) = locate(index)
            let row = offset / columns
            let column = offset % columns
            if direction == .up {
                if row > 0 { return start(of: section) + (row - 1) * columns + column }
                guard let previous = (0..<section).last(where: { sectionCounts[$0] > 0 }) else { return index }
                let lastRow = (sectionCounts[previous] - 1) / columns
                return start(of: previous) + min(lastRow * columns + column, sectionCounts[previous] - 1)
            }
            let lastRow = (sectionCounts[section] - 1) / columns
            if row < lastRow { return start(of: section) + min((row + 1) * columns + column, sectionCounts[section] - 1) }
            guard let next = (section + 1..<sectionCounts.count).first(where: { sectionCounts[$0] > 0 }) else { return index }
            return start(of: next) + min(column, sectionCounts[next] - 1)
        }
    }

    private func start(of section: Int) -> Int {
        sectionCounts.prefix(section).reduce(0, +)
    }

    private func locate(_ index: Int) -> (section: Int, offset: Int) {
        var remaining = index
        for (section, count) in sectionCounts.enumerated() {
            if remaining < count { return (section, remaining) }
            remaining -= count
        }
        return (sectionCounts.count - 1, 0)
    }
}
