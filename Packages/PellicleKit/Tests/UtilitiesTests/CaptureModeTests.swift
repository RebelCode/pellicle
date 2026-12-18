import Testing
@testable import Utilities

struct CaptureModeTests {
    @Test func everyModeHasItsOwnKey() {
        let keys = CaptureMode.allCases.map(\.key)
        #expect(Set(keys).count == keys.count)
        #expect(!keys.contains("c"), "C copies the colour under the pointer")
        for mode in CaptureMode.allCases {
            #expect(CaptureMode(key: mode.key) == mode)
            #expect(CaptureMode(key: Character(mode.key.uppercased())) == mode)
        }
        #expect(CaptureMode(key: "x") == nil)
    }

    @Test func onlyStillsWaitForTheTimer() {
        #expect(CaptureMode.allCases.filter(\.supportsTimer) == [.area, .window, .fullscreen, .text])
        #expect(CaptureMode.allCases.filter { !$0.usesArea } == [.window, .fullscreen])
    }

    @Test func timerCyclesThroughChoicesAndOff() {
        #expect(SelfTimer.next(after: 0) == 3)
        #expect(SelfTimer.next(after: 3) == 5)
        #expect(SelfTimer.next(after: 5) == 10)
        #expect(SelfTimer.next(after: 10) == 0)
        #expect(SelfTimer.next(after: 7) == 0)
        #expect(SelfTimer.choices.contains(SelfTimer.defaultSeconds))
    }
}

struct AfterCapturePlanTests {
    @Test func settingsApplyWithoutAnOverride() {
        let plan = AfterCapturePlan(showQuickAccess: true, copy: true, save: false, annotate: true)
        #expect(plan == AfterCapturePlan(showQuickAccess: true, copy: true, annotate: true))
    }

    @Test func anOverrideReplacesEverySetting() {
        for action in AfterCaptureAction.allCases {
            let plan = AfterCapturePlan(showQuickAccess: true, copy: true, save: true, annotate: true, override: action)
            #expect(!plan.showQuickAccess)
            #expect(plan.copy == (action == .copy))
            #expect(plan.save == (action == .save))
            #expect(plan.annotate == (action == .annotate))
            #expect(plan.pin == (action == .pin))
        }
    }

    @Test func recordingsSkipTheEditorAndPins() {
        #expect(!AfterCapturePlan(showQuickAccess: true, copy: false, save: false, annotate: true, isVideo: true).annotate)
        #expect(AfterCapturePlan(showQuickAccess: false, copy: false, save: false, annotate: false, override: .pin, isVideo: true) == AfterCapturePlan())
    }
}
