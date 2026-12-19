import Testing
import Utilities

struct GridNavigationTests {
    // Two days: 5 items over 3 columns (rows 0-2, 3-4), then 4 items (rows 5-7, 8).
    let grid = GridNavigation(sectionCounts: [5, 4], columns: 3)

    @Test func noSelectionPicksTheFirstItem() {
        #expect(grid.move(from: nil, .down) == 0)
        #expect(grid.move(from: 42, .left) == 0)
        #expect(GridNavigation(sectionCounts: [], columns: 3).move(from: nil, .down) == nil)
    }

    @Test func leftAndRightRunThroughEveryItemAndStopAtTheEnds() {
        #expect(grid.move(from: 0, .left) == 0)
        #expect(grid.move(from: 4, .right) == 5)
        #expect(grid.move(from: 8, .right) == 8)
    }

    @Test func downKeepsTheColumnAndClampsToAShortRow() {
        #expect(grid.move(from: 1, .down) == 4)
        #expect(grid.move(from: 2, .down) == 4)
    }

    @Test func downAndUpCrossSections() {
        #expect(grid.move(from: 4, .down) == 6)
        #expect(grid.move(from: 3, .down) == 5)
        #expect(grid.move(from: 6, .up) == 4)
        #expect(grid.move(from: 7, .up) == 4)
        #expect(grid.move(from: 5, .up) == 3)
    }

    @Test func edgesStayPut() {
        #expect(grid.move(from: 1, .up) == 1)
        #expect(grid.move(from: 8, .down) == 8)
    }

    @Test func emptySectionsAreSkipped() {
        let gappy = GridNavigation(sectionCounts: [2, 0, 2], columns: 4)
        #expect(gappy.move(from: 1, .down) == 3)
        #expect(gappy.move(from: 2, .up) == 0)
    }

    @Test func adaptiveColumnsMatchAnAdaptiveGrid() {
        #expect(GridNavigation.adaptiveColumns(width: 900, minimumItemWidth: 184, spacing: 16) == 4)
        #expect(GridNavigation.adaptiveColumns(width: 584, minimumItemWidth: 184, spacing: 16) == 3)
        #expect(GridNavigation.adaptiveColumns(width: 583, minimumItemWidth: 184, spacing: 16) == 2)
        #expect(GridNavigation.adaptiveColumns(width: 100, minimumItemWidth: 184, spacing: 16) == 1)
    }
}
