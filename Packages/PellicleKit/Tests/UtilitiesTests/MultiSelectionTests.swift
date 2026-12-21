import Testing
@testable import Utilities

@Suite struct MultiSelectionTests {
    private let order = ["a", "b", "c", "d", "e"]

    @Test func plainClickSelectsOne() {
        var selection = MultiSelection<String>()
        selection.click("b", .plain, order: order)
        selection.click("d", .plain, order: order)
        #expect(selection.selected == ["d"] && selection.cursor == "d" && selection.anchor == "d")
    }

    @Test func toggleAddsAndRemoves() {
        var selection = MultiSelection<String>()
        selection.click("a", .plain, order: order)
        selection.click("c", .toggle, order: order)
        selection.click("e", .toggle, order: order)
        #expect(selection.ordered(order) == ["a", "c", "e"])
        selection.click("c", .toggle, order: order)
        #expect(selection.ordered(order) == ["a", "e"])
        #expect(selection.cursor == "e")
        selection.click("e", .toggle, order: order)
        #expect(selection.ordered(order) == ["a"] && selection.cursor == "a")
    }

    @Test func extendSelectsTheRunFromTheAnchorEitherWay() {
        var selection = MultiSelection<String>()
        selection.click("b", .plain, order: order)
        selection.click("d", .extend, order: order)
        #expect(selection.ordered(order) == ["b", "c", "d"])
        selection.click("a", .extend, order: order)
        #expect(selection.ordered(order) == ["a", "b"])
        #expect(selection.anchor == "b" && selection.cursor == "a")
    }

    @Test func extendWithoutAnAnchorSelectsOne() {
        var selection = MultiSelection<String>()
        selection.click("c", .extend, order: order)
        #expect(selection.selected == ["c"])
    }

    @Test func moveExtendingGrowsFromTheAnchor() {
        var selection = MultiSelection<String>()
        selection.move(to: "b", extending: false, order: order)
        selection.move(to: "c", extending: true, order: order)
        selection.move(to: "d", extending: true, order: order)
        #expect(selection.ordered(order) == ["b", "c", "d"] && selection.cursor == "d")
        selection.move(to: "e", extending: false, order: order)
        #expect(selection.selected == ["e"])
    }

    @Test func selectAllKeepsACursorInside() {
        var selection = MultiSelection<String>()
        selection.selectAll(order)
        #expect(selection.count == 5 && selection.cursor == "a")
        selection.click("c", .plain, order: order)
        selection.selectAll(order)
        #expect(selection.cursor == "c")
    }

    @Test func keepDropsItemsThatAreGone() {
        var selection = MultiSelection<String>()
        selection.click("b", .plain, order: order)
        selection.click("d", .extend, order: order)
        selection.keep(only: ["a", "c", "e"])
        #expect(selection.ordered(order) == ["c"])
        #expect(selection.cursor == "c" && selection.anchor == nil)
        selection.keep(only: [])
        #expect(selection.isEmpty && selection.cursor == nil)
    }

    @Test func menuTargetsTheSelectionOnlyWhenOpenedOnIt() {
        var selection = MultiSelection<String>()
        selection.click("a", .plain, order: order)
        selection.click("c", .toggle, order: order)
        #expect(selection.targets(forMenuOn: "c", order: order) == ["a", "c"])
        #expect(selection.targets(forMenuOn: "e", order: order) == ["e"])
    }

    @Test func clearEmptiesEverything() {
        var selection = MultiSelection<String>()
        selection.selectAll(order)
        selection.clear()
        #expect(selection.isEmpty && selection.anchor == nil && selection.cursor == nil)
    }
}
