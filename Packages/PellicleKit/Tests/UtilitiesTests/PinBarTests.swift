import CoreGraphics
import Testing
@testable import Utilities

@Suite struct PinBarTests {
    private let fixed: CGFloat = 68
    private let optional: [CGFloat] = [32, 32, 32, 41]

    @Test func widePinsKeepEveryControl() {
        #expect(PinBar.fittingCount(fixedWidth: fixed, optionalWidths: optional, pinWidth: 600) == 4)
    }

    @Test func barMayReachPastThePinByTheOverhang() {
        #expect(PinBar.fittingCount(fixedWidth: fixed, optionalWidths: optional, pinWidth: 205 - PinBar.overhang) == 4)
        #expect(PinBar.fittingCount(fixedWidth: fixed, optionalWidths: optional, pinWidth: 204 - PinBar.overhang) == 3)
    }

    @Test func dropsFromTheEndOfTheList() {
        #expect(PinBar.fittingCount(fixedWidth: fixed, optionalWidths: optional, pinWidth: 100) == 2)
    }

    @Test func tinyPinsKeepOnlyTheFixedControls() {
        #expect(PinBar.fittingCount(fixedWidth: fixed, optionalWidths: optional, pinWidth: 20) == 0)
        #expect(PinBar.fittingCount(fixedWidth: fixed, optionalWidths: [], pinWidth: 600) == 0)
    }
}
