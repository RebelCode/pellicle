import CoreGraphics
import Testing
@testable import Utilities

@Suite struct CanvasViewportTests {
    @Test func fitNeverEnlargesSmallContent() {
        #expect(CanvasViewport.fitZoom(content: CGSize(width: 200, height: 100), available: CGSize(width: 800, height: 600)) == 1)
        #expect(CanvasViewport.fitZoom(content: CGSize(width: 1600, height: 600), available: CGSize(width: 800, height: 600)) == 0.5)
        #expect(CanvasViewport.fitZoom(content: .zero, available: CGSize(width: 800, height: 600)) == 1)
    }

    @Test func stepsWalkTheLadderAndStopAtTheEnds() {
        #expect(CanvasViewport.zoomIn(from: 1) == 1.25)
        #expect(CanvasViewport.zoomIn(from: 0.86) == 1)
        #expect(CanvasViewport.zoomOut(from: 0.86) == 0.75)
        #expect(CanvasViewport.zoomOut(from: 1) == 0.75)
        #expect(CanvasViewport.zoomIn(from: 8) == 8)
        #expect(CanvasViewport.zoomOut(from: 0.1) == 0.1)
    }

    @Test func contentThatFitsStaysCentred() {
        let offset = CanvasViewport.clampedOffset(CGPoint(x: 300, y: -300), content: CGSize(width: 200, height: 100), zoom: 1, view: CGSize(width: 800, height: 600), margin: 20)
        #expect(offset == .zero)
    }

    @Test func largeContentPansUntilItsEdgeReachesTheMargin() {
        let offset = CanvasViewport.clampedOffset(CGPoint(x: 5000, y: -5000), content: CGSize(width: 1000, height: 1000), zoom: 2, view: CGSize(width: 800, height: 600), margin: 20)
        #expect(offset == CGPoint(x: 620, y: -720))
    }

    @Test func zoomingKeepsTheAnchorStill() {
        let view = CGRect(x: 0, y: 0, width: 800, height: 600)
        let content = CGSize(width: 400, height: 300)
        let anchor = CGPoint(x: 300, y: 200)
        let before = CanvasViewport.origin(content: content, zoom: 1, view: view, offset: .zero)
        let contentPoint = CGPoint(x: anchor.x - before.x, y: anchor.y - before.y)

        let offset = CanvasViewport.offset(keeping: anchor, from: 1, to: 2.5, offset: .zero, content: content, view: view)
        let after = CanvasViewport.origin(content: content, zoom: 2.5, view: view, offset: offset)
        #expect(abs(after.x + contentPoint.x * 2.5 - anchor.x) < 0.0001)
        #expect(abs(after.y + contentPoint.y * 2.5 - anchor.y) < 0.0001)
    }

    @Test func labelsRoundToWholePercent() {
        #expect(CanvasViewport.label(for: 0.857) == "86%")
        #expect(CanvasViewport.label(for: 2) == "200%")
    }
}
