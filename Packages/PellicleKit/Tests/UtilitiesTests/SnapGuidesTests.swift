import CoreGraphics
import Testing
@testable import Utilities

struct SnapGuidesTests {
    private let window = CGRect(x: 100, y: 100, width: 400, height: 300)

    @Test func everySideOfALoneWindowIsAGuide() {
        let guides = SnapGuides(frontToBack: [window]).guides
        #expect(guides.count == 4)
        #expect(Set(guides.filter { $0.axis == .vertical }.map(\.position)) == [100, 500])
        #expect(Set(guides.filter { $0.axis == .horizontal }.map(\.position)) == [100, 400])
        #expect(guides.allSatisfy { $0.axis == .vertical ? $0.span == 100...400 : $0.span == 100...500 })
    }

    @Test func aWindowInFrontHidesTheStretchItCovers() {
        let front = CGRect(x: 50, y: 200, width: 100, height: 100)
        let guides = SnapGuides(frontToBack: [front, window]).guides
        let left = guides.filter { $0.axis == .vertical && $0.position == 100 }.map(\.span)
        #expect(left == [100...200, 300...400])
        // The front window's own right side at x 150 is whole.
        #expect(guides.contains(SnapGuides.Guide(axis: .vertical, position: 150, span: 200...300)))
    }

    @Test func aWindowCoveringAnEdgeEntirelyRemovesIt() {
        let front = CGRect(x: 0, y: 0, width: 300, height: 1000)
        let guides = SnapGuides(frontToBack: [front, window]).guides
        #expect(!guides.contains { $0.axis == .vertical && $0.position == 100 })
        #expect(guides.contains { $0.axis == .vertical && $0.position == 500 })
    }

    @Test func touchingWindowsDontHideEachOther() {
        let neighbour = CGRect(x: 500, y: 100, width: 200, height: 300)
        let guides = SnapGuides(frontToBack: [neighbour, window]).guides
        #expect(guides.filter { $0.axis == .vertical && $0.position == 500 }.count == 2)
    }

    @Test func snapsOnlyWithinTheThreshold() {
        let guides = SnapGuides(frontToBack: [window])
        #expect(guides.guide(near: 106, axis: .vertical, along: 150...200)?.position == 100)
        #expect(guides.guide(near: 92, axis: .vertical, along: 150...200)?.position == 100)
        #expect(guides.guide(near: 109, axis: .vertical, along: 150...200) == nil)
    }

    @Test func anEdgeOnlySnapsToAWindowItRunsAlongside() {
        let guides = SnapGuides(frontToBack: [window])
        #expect(guides.guide(near: 101, axis: .vertical, along: 600...700) == nil)
        #expect(guides.guide(near: 101, axis: .vertical, along: 395...700)?.position == 100)
    }

    @Test func theNearestGuideWins() {
        let inner = CGRect(x: 104, y: 120, width: 100, height: 100)
        let guides = SnapGuides(frontToBack: [inner, window])
        #expect(guides.guide(near: 103, axis: .vertical, along: 150...160)?.position == 104)
        #expect(guides.guide(near: 101, axis: .vertical, along: 150...160)?.position == 100)
    }

    @Test func aDraggedCornerSnapsOnBothAxes() {
        let guides = SnapGuides(frontToBack: [window])
        let result = guides.snap(CGPoint(x: 497, y: 404), spanX: 200...497, spanY: 250...404)
        #expect(result.point == CGPoint(x: 500, y: 400))
        #expect(result.guides.count == 2)
        let free = guides.snap(CGPoint(x: 470, y: 380), spanX: 200...470, spanY: 250...380)
        #expect(free.point == CGPoint(x: 470, y: 380) && free.guides.isEmpty)
    }

    @Test func anEdgeDragOnlyMovesItsOwnCoordinate() {
        let guides = SnapGuides(frontToBack: [window])
        let result = guides.snap(CGPoint(x: 497, y: 403), spanX: nil, spanY: 200...300)
        #expect(result.point == CGPoint(x: 500, y: 403))
    }

    @Test func aMovedRectLinesUpItsNearestSide() {
        let guides = SnapGuides(frontToBack: [window])
        let moved = guides.snapMove(CGRect(x: 205, y: 395, width: 290, height: 100))
        #expect(moved.offset == CGVector(dx: 5, dy: 5))
        #expect(moved.guides.map(\.position) == [500, 400])
        let lockedX = guides.snapMove(CGRect(x: 205, y: 395, width: 290, height: 100), horizontally: false)
        #expect(lockedX.offset == CGVector(dx: 0, dy: 5))
    }

    @Test func usableAreaEdgesSitBehindWindows() {
        let usable = CGRect(x: 0, y: 70, width: 1512, height: 879)
        let guides = SnapGuides(frontToBack: [], extra: [usable])
        #expect(guides.guide(near: 76, axis: .horizontal, along: 300...400)?.position == 70)
        #expect(guides.guide(near: 945, axis: .horizontal, along: 300...400)?.position == 949)
    }

    @Test func noWindowsMeansNoGuides() {
        let guides = SnapGuides(frontToBack: [])
        #expect(guides.guides.isEmpty)
        #expect(guides.snap(CGPoint(x: 3, y: 3), spanX: 0...3, spanY: 0...3).guides.isEmpty)
    }
}
