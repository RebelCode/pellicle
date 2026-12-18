import CoreGraphics
import Testing
@testable import Utilities

@Suite struct SelectionGeometryTests {
    private let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test func drawsFromEitherDirection() {
        let rect = SelectionGeometry.drawn(from: CGPoint(x: 300, y: 300), to: CGPoint(x: 100, y: 450), aspect: nil, fromCenter: false, within: bounds)
        #expect(rect == CGRect(x: 100, y: 300, width: 200, height: 150))
    }

    @Test func aspectFollowsTheLongerDrag() {
        let rect = SelectionGeometry.drawn(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 260, y: 140), aspect: 16.0 / 9, fromCenter: false, within: bounds)
        #expect(rect == CGRect(x: 100, y: 100, width: 160, height: 90))
        let square = SelectionGeometry.drawn(from: CGPoint(x: 500, y: 500), to: CGPoint(x: 480, y: 400), aspect: 1, fromCenter: false, within: bounds)
        #expect(square == CGRect(x: 400, y: 400, width: 100, height: 100))
    }

    @Test func fromCenterGrowsBothWays() {
        let rect = SelectionGeometry.drawn(from: CGPoint(x: 500, y: 400), to: CGPoint(x: 550, y: 430), aspect: nil, fromCenter: true, within: bounds)
        #expect(rect == CGRect(x: 450, y: 370, width: 100, height: 60))
    }

    @Test func lockedAspectShrinksToStayOnScreen() {
        let rect = SelectionGeometry.drawn(from: CGPoint(x: 900, y: 700), to: CGPoint(x: 1200, y: 720), aspect: 2, fromCenter: false, within: bounds)
        #expect(rect.maxX <= bounds.maxX && rect.maxY <= bounds.maxY)
        #expect(abs(rect.width / rect.height - 2) < 0.0001)
        #expect(rect.minX == 900 && rect.minY == 700)
    }

    @Test func freeDrawIsClippedToBounds() {
        let rect = SelectionGeometry.drawn(from: CGPoint(x: 900, y: 100), to: CGPoint(x: 1200, y: -50), aspect: nil, fromCenter: false, within: bounds)
        #expect(rect == CGRect(x: 900, y: 0, width: 100, height: 100))
    }

    @Test func edgeHandleMovesOneSide() {
        let start = CGRect(x: 100, y: 100, width: 200, height: 100)
        let rect = SelectionGeometry.resized(start, handle: ResizeHandle(x: .max, y: nil), to: CGPoint(x: 360, y: 999), aspect: nil, fromCenter: false, within: bounds)
        #expect(rect == CGRect(x: 100, y: 100, width: 260, height: 100))
    }

    @Test func cornerHandleFlipsPastTheOppositeCorner() {
        let start = CGRect(x: 100, y: 100, width: 200, height: 100)
        let rect = SelectionGeometry.resized(start, handle: ResizeHandle(x: .max, y: .max), to: CGPoint(x: 50, y: 60), aspect: nil, fromCenter: false, within: bounds)
        #expect(rect == CGRect(x: 50, y: 60, width: 50, height: 40))
    }

    @Test func optionResizesAroundTheCentre() {
        let start = CGRect(x: 100, y: 100, width: 200, height: 100)
        let rect = SelectionGeometry.resized(start, handle: ResizeHandle(x: .min, y: nil), to: CGPoint(x: 150, y: 0), aspect: nil, fromCenter: true, within: bounds)
        #expect(rect == CGRect(x: 150, y: 100, width: 100, height: 100))
    }

    @Test func edgeHandleWithAspectGrowsTheOtherSideEvenly() {
        let start = CGRect(x: 100, y: 100, width: 200, height: 100)
        let rect = SelectionGeometry.resized(start, handle: ResizeHandle(x: .max, y: nil), to: CGPoint(x: 500, y: 0), aspect: 2, fromCenter: false, within: bounds)
        #expect(rect == CGRect(x: 100, y: 50, width: 400, height: 200))
    }

    @Test func cornerHandleWithAspectKeepsTheOppositeCorner() {
        let start = CGRect(x: 100, y: 100, width: 200, height: 100)
        let rect = SelectionGeometry.resized(start, handle: ResizeHandle(x: .max, y: .max), to: CGPoint(x: 500, y: 150), aspect: 2, fromCenter: false, within: bounds)
        #expect(rect == CGRect(x: 100, y: 100, width: 400, height: 200))
    }

    @Test func moveStaysOnScreenAndKeepsSize() {
        let rect = SelectionGeometry.moved(CGRect(x: 900, y: 10, width: 200, height: 100), by: CGVector(dx: 50, dy: -40), within: bounds)
        #expect(rect == CGRect(x: 800, y: 0, width: 200, height: 100))
    }

    @Test func axisLockKeepsTheLargerComponent() {
        #expect(SelectionGeometry.axisLocked(CGVector(dx: 12, dy: -5)) == CGVector(dx: 12, dy: 0))
        #expect(SelectionGeometry.axisLocked(CGVector(dx: 3, dy: -9)) == CGVector(dx: 0, dy: -9))
    }

    @Test func typedSizeKeepsTheTopLeftCorner() {
        let rect = SelectionGeometry.sized(CGRect(x: 100, y: 500, width: 200, height: 100), to: CGSize(width: 640, height: 360), within: bounds)
        #expect(rect == CGRect(x: 100, y: 240, width: 640, height: 360))
    }

    @Test func typedSizeLargerThanTheScreenIsCapped() {
        let rect = SelectionGeometry.sized(CGRect(x: 100, y: 500, width: 200, height: 100), to: CGSize(width: 4000, height: 50), within: bounds)
        #expect(rect == CGRect(x: 0, y: 550, width: 1000, height: 50))
    }

    @Test func reshapeKeepsCentreAndArea() {
        let rect = SelectionGeometry.reshaped(CGRect(x: 400, y: 300, width: 200, height: 200), aspect: 4, within: bounds)
        #expect(rect == CGRect(x: 300, y: 350, width: 400, height: 100))
    }

    @Test func reshapeFitsTheScreen() {
        let rect = SelectionGeometry.reshaped(CGRect(x: 0, y: 0, width: 1000, height: 800), aspect: 1, within: bounds)
        #expect(rect.width == 800 && rect.height == 800)
        #expect(bounds.contains(rect))
    }

    @Test func snapsEdgesToWholePoints() {
        let rect = SelectionGeometry.snapped(CGRect(x: 10.4, y: 20.6, width: 99.3, height: 50.2))
        #expect(rect == CGRect(x: 10, y: 21, width: 100, height: 50))
    }

    @Test func findsCornersBeforeEdges() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 100)
        #expect(SelectionGeometry.handle(at: CGPoint(x: 103, y: 197), in: rect, radius: 6) == ResizeHandle(x: .min, y: .max))
        #expect(SelectionGeometry.handle(at: CGPoint(x: 200, y: 98), in: rect, radius: 6) == ResizeHandle(x: nil, y: .min))
        #expect(SelectionGeometry.handle(at: CGPoint(x: 304, y: 150), in: rect, radius: 6) == ResizeHandle(x: .max, y: nil))
        #expect(SelectionGeometry.handle(at: CGPoint(x: 200, y: 150), in: rect, radius: 6) == nil)
        #expect(SelectionGeometry.handle(at: CGPoint(x: 330, y: 150), in: rect, radius: 6) == nil)
    }

    @Test func aspectMatchesOrientation() {
        let wide = AspectRatio(width: 16, height: 9)
        #expect(wide.value(matching: CGSize(width: 300, height: 100)) == 16.0 / 9)
        #expect(wide.value(matching: CGSize(width: 100, height: 300)) == 9.0 / 16)
        #expect(wide.label == "16:9")
    }
}
