import CoreGraphics
import Foundation
import Testing
@testable import Annotation

@Suite struct AnnotationEditingTests {
    private func box(_ x: CGFloat, _ y: CGFloat, kind: AnnotationItem.Kind = .rectangle) -> AnnotationItem {
        AnnotationItem(kind: kind, start: CGPoint(x: x, y: y), end: CGPoint(x: x + 20, y: y + 10))
    }

    private func document(_ items: [AnnotationItem]) -> AnnotationDocument {
        AnnotationDocument(size: CGSize(width: 400, height: 300), items: items)
    }

    @Test func duplicatesGetNewIDsAndMoveTogether() {
        let a = box(10, 10), b = box(50, 50)
        var doc = document([a, b, box(200, 200)])
        let ids = doc.duplicate([b.id, a.id], offsetBy: CGVector(dx: 12, dy: 12))

        #expect(ids.count == 2)
        #expect(doc.items.count == 5)
        #expect(Set(ids).isDisjoint(with: [a.id, b.id]))
        #expect(doc.items[3].start == CGPoint(x: 22, y: 22))
        #expect(doc.items[4].start == CGPoint(x: 62, y: 62))
        #expect(doc.items[3].color == a.color && doc.items[3].kind == a.kind)
    }

    @Test func movingShiftsOnlyTheChosenItems() {
        let pen = AnnotationItem(kind: .pen, points: [CGPoint(x: 1, y: 1), CGPoint(x: 5, y: 9)])
        let still = box(100, 100)
        var doc = document([pen, still])
        doc.move([pen.id], by: CGVector(dx: 3, dy: -1))

        #expect(doc.items[0].points == [CGPoint(x: 4, y: 0), CGPoint(x: 8, y: 8)])
        #expect(doc.items[1] == still)
    }

    @Test func marqueeFindsItemsItTouches() {
        let a = box(10, 10), b = box(100, 100), c = box(300, 250)
        let doc = document([a, b, c])
        #expect(doc.ids(intersecting: CGRect(x: 0, y: 0, width: 120, height: 105)) == [a.id, b.id])
        #expect(doc.ids(intersecting: CGRect(x: 380, y: 10, width: 10, height: 10)).isEmpty)
    }

    @Test func pasteStepsWhileOnTheImageAndCentresOtherwise() {
        let doc = document([])
        let near = [box(10, 10)]
        #expect(doc.pasteOffset(for: near, step: CGVector(dx: 16, dy: 16)) == CGVector(dx: 16, dy: 16))

        let outside = [box(900, 900)]
        let offset = doc.pasteOffset(for: outside, step: CGVector(dx: 16, dy: 16))
        let placed = AnnotationRenderer.bounds(of: outside[0]).offsetBy(dx: offset.dx, dy: offset.dy)
        #expect(abs(placed.midX - 200) < 0.001 && abs(placed.midY - 150) < 0.001)
    }

    @Test func frontAndBackMoveTheSelectionAsABlock() {
        let a = box(0, 0), b = box(1, 1), c = box(2, 2), d = box(3, 3)
        var doc = document([a, b, c, d])
        doc.arrange([a.id, c.id], .front)
        #expect(doc.items.map(\.id) == [b.id, d.id, a.id, c.id])
        doc.arrange([c.id], .back)
        #expect(doc.items.map(\.id) == [c.id, b.id, d.id, a.id])
    }

    @Test func forwardAndBackwardStepOnePlace() {
        let a = box(0, 0), b = box(1, 1), c = box(2, 2), d = box(3, 3)
        var doc = document([a, b, c, d])
        doc.arrange([a.id, b.id], .forward)
        #expect(doc.items.map(\.id) == [c.id, a.id, b.id, d.id])
        doc.arrange([d.id], .forward)
        #expect(doc.items.map(\.id) == [c.id, a.id, b.id, d.id])
        doc.arrange([d.id], .backward)
        #expect(doc.items.map(\.id) == [c.id, a.id, d.id, b.id])
    }

    @Test func restackingKeepsCounterNumbers() {
        let one = box(0, 0, kind: .counter), shape = box(5, 5), two = box(9, 9, kind: .counter)
        var doc = document([one, shape, two])
        doc.arrange([one.id], .front)

        #expect(doc.counterNumber(of: one) == 1)
        #expect(doc.counterNumber(of: two) == 2)
        #expect(doc.items.map(\.id) == [shape.id, one.id, two.id])
    }
}
