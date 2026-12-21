import CoreGraphics
import Testing
@testable import Trimming

@Suite struct ExportLayoutTests {
    private let content = CGSize(width: 1920, height: 1080)

    @Test func cropsToTheTargetShapeAroundTheFocus() {
        let centred = FillCrop.rect(content: content, ratio: 9.0 / 16.0, focus: CGPoint(x: 0.5, y: 0.5))
        #expect(centred.height == 1080 && centred.width == 608)
        #expect(abs(centred.midX - 960) <= 1)
        let left = FillCrop.rect(content: content, ratio: 9.0 / 16.0, focus: CGPoint(x: 0, y: 0.5))
        #expect(left.minX == 0)
        let right = FillCrop.rect(content: content, ratio: 9.0 / 16.0, focus: CGPoint(x: 1, y: 0.5))
        #expect(right.maxX == 1920)
        let square = FillCrop.rect(content: content, ratio: 1, focus: CGPoint(x: 0.5, y: 0.5))
        #expect(square.size == CGSize(width: 1080, height: 1080))
        let wide = FillCrop.rect(content: CGSize(width: 1000, height: 1000), ratio: 16.0 / 9.0, focus: CGPoint(x: 0.5, y: 0.9))
        #expect(wide.width == 1000 && wide.height == 563 && wide.maxY == 1000)
    }

    @Test func rendersAtTheShorterSide() {
        #expect(FillCrop.outputSize(content: content, ratio: 9.0 / 16.0) == CGSize(width: 1080, height: 1920))
        #expect(FillCrop.outputSize(content: content, ratio: 1) == CGSize(width: 1080, height: 1080))
        let odd = FillCrop.outputSize(content: CGSize(width: 1001, height: 777), ratio: 16.0 / 9.0)
        #expect(Int(odd.width) % 2 == 0 && Int(odd.height) % 2 == 0)
    }

    @Test func draggingThePictureMovesTheFocusTheOtherWay() {
        let start = CGPoint(x: 0.5, y: 0.5)
        let dragged = FillCrop.focus(start, draggedBy: CGSize(width: 100, height: 0), preview: CGSize(width: 304, height: 540), content: content, ratio: 9.0 / 16.0)
        #expect(dragged.x < 0.5 && abs(dragged.y - 0.5) < 1e-9)
        let far = FillCrop.focus(start, draggedBy: CGSize(width: 10_000, height: 0), preview: CGSize(width: 304, height: 540), content: content, ratio: 9.0 / 16.0)
        #expect(FillCrop.rect(content: content, ratio: 9.0 / 16.0, focus: far).minX == 0)
    }

    @Test func namesTheLayoutOfARatio() {
        #expect(ExportLayout.matching(ratio: 16.0 / 9.0) == .landscape)
        #expect(ExportLayout.matching(ratio: 9.0 / 16.0) == .vertical)
        #expect(ExportLayout.matching(ratio: 1) == .square)
        #expect(ExportLayout.matching(ratio: 4.0 / 3.0) == .original)
        #expect(ExportLayout.matching(ratio: nil) == .original)
    }
}
