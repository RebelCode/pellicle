import CoreGraphics
import Testing
import Utilities

struct AutomationAreaTests {
    private func values(_ dictionary: [String: String]) -> (String) -> String? { { dictionary[$0] } }

    @Test func noAreaGivenIsNil() throws {
        #expect(try AutomationArea.parse(values([:])) == nil)
        #expect(try AutomationArea.parse(values(["action": "copy"])) == nil)
    }

    @Test func fullAreaParses() throws {
        let area = try AutomationArea.parse(values(["x": "10", "y": "20.5", "width": "300", "height": "200", "display": "2"]))
        #expect(area == AutomationArea(rect: CGRect(x: 10, y: 20.5, width: 300, height: 200), display: 2))
        let short = try AutomationArea.parse(values(["x": "0", "y": "0", "w": "5", "h": "6"]))
        #expect(short?.rect == CGRect(x: 0, y: 0, width: 5, height: 6))
    }

    @Test func badAreasThrow() {
        #expect(throws: AutomationArea.Failure.incomplete) { try AutomationArea.parse(values(["x": "1", "y": "2"])) }
        #expect(throws: AutomationArea.Failure.notANumber("width")) { try AutomationArea.parse(values(["x": "1", "y": "2", "width": "wide", "height": "3"])) }
        #expect(throws: AutomationArea.Failure.empty) { try AutomationArea.parse(values(["x": "1", "y": "2", "width": "0", "height": "3"])) }
        #expect(throws: AutomationArea.Failure.notANumber("display")) { try AutomationArea.parse(values(["display": "main"])) }
        #expect(throws: AutomationArea.Failure.notANumber("x")) { try AutomationArea.parse(values(["x": "inf", "y": "2", "width": "3", "height": "3"])) }
    }

    @Test func displayNumbersStartAtOne() throws {
        #expect(try AutomationArea.displayIndex(nil, count: 2) == nil)
        #expect(try AutomationArea.displayIndex(1, count: 2) == 0)
        #expect(try AutomationArea.displayIndex(2, count: 2) == 1)
        #expect(throws: AutomationArea.Failure.noSuchDisplay(3)) { try AutomationArea.displayIndex(3, count: 2) }
        #expect(throws: AutomationArea.Failure.noSuchDisplay(0)) { try AutomationArea.displayIndex(0, count: 2) }
    }

    @Test func areaIsPlacedFromTheDisplaysBottomLeftAndClipped() {
        let secondary = CGRect(x: 1512, y: -200, width: 1920, height: 1080)
        let area = AutomationArea(rect: CGRect(x: 100, y: 50, width: 400, height: 300))
        #expect(area.appKitRect(onDisplayAt: secondary) == CGRect(x: 1612, y: -150, width: 400, height: 300))
        let overhanging = AutomationArea(rect: CGRect(x: 1800, y: 1000, width: 400, height: 300))
        #expect(overhanging.appKitRect(onDisplayAt: secondary) == CGRect(x: 3312, y: 800, width: 120, height: 80))
        let off = AutomationArea(rect: CGRect(x: 5000, y: 0, width: 10, height: 10))
        #expect(off.appKitRect(onDisplayAt: secondary) == nil)
    }

    @Test func flags() {
        #expect(AutomationFlag.parse("1") == true)
        #expect(AutomationFlag.parse("TRUE") == true)
        #expect(AutomationFlag.parse("no") == false)
        #expect(AutomationFlag.parse(nil) == nil)
        #expect(AutomationFlag.parse("maybe") == nil)
    }
}
