import Testing
import Utilities

struct AfterCaptureChoicesTests {
    private let screenshot = AfterCaptureChoices(showQuickAccess: false, copy: true, save: false, annotate: true, pin: true)
    private let recording = AfterCaptureChoices(showQuickAccess: true, copy: false, save: true, annotate: true, pin: true)

    @Test func screenshotsFollowTheScreenshotChoices() {
        let plan = AfterCapturePlan(screenshot: screenshot, recording: recording, isVideo: false)
        #expect(plan == AfterCapturePlan(copy: true, annotate: true, pin: true))
    }

    @Test func recordingsFollowTheRecordingChoicesWithoutEditorOrPin() {
        let plan = AfterCapturePlan(screenshot: screenshot, recording: recording, isVideo: true)
        #expect(plan == AfterCapturePlan(showQuickAccess: true, save: true))
    }

    @Test func anOverrideReplacesBothSets() {
        #expect(AfterCapturePlan(screenshot: screenshot, recording: recording, override: .save, isVideo: false) == AfterCapturePlan(save: true))
        #expect(AfterCapturePlan(screenshot: screenshot, recording: recording, override: .pin, isVideo: false) == AfterCapturePlan(pin: true))
        #expect(AfterCapturePlan(screenshot: screenshot, recording: recording, override: .pin, isVideo: true) == AfterCapturePlan())
        #expect(AfterCapturePlan(screenshot: screenshot, recording: recording, override: .copy, isVideo: true) == AfterCapturePlan(copy: true))
    }

    @Test func pinAloneIsAPlan() {
        let pinOnly = AfterCaptureChoices(pin: true)
        #expect(!pinOnly.keepsNothing)
        #expect(AfterCapturePlan(screenshot: pinOnly, recording: AfterCaptureChoices(), isVideo: false).pin)
        #expect(AfterCaptureChoices().keepsNothing)
    }
}
