import KeyboardShortcuts
import Utilities

extension KeyboardShortcuts.Name {
    static let captureArea = Self("captureArea", initial: .init(.four, modifiers: [.option, .shift]))
    static let captureFullscreen = Self("captureFullscreen", initial: .init(.three, modifiers: [.option, .shift]))
    static let captureWindow = Self("captureWindow", initial: .init(.five, modifiers: [.option, .shift]))
    static let capturePreviousArea = Self("capturePreviousArea", initial: .init(.six, modifiers: [.option, .shift]))
    static let captureText = Self("captureText", initial: .init(.two, modifiers: [.option, .shift]))
    static let captureTextWithoutLineBreaks = Self("captureTextWithoutLineBreaks")
    static let recordScreen = Self("recordScreen", initial: .init(.r, modifiers: [.option, .shift]))
    static let captureScrolling = Self("captureScrolling", initial: .init(.s, modifiers: [.option, .shift]))
    static let allInOne = Self("allInOne", initial: .init(.a, modifiers: [.option, .shift]))
    static let selfTimer = Self("selfTimer")
    static let captureAreaCopy = Self("captureAreaCopy")
    static let captureAreaSave = Self("captureAreaSave")
    static let captureAreaAnnotate = Self("captureAreaAnnotate")
    static let captureAreaPin = Self("captureAreaPin")
    static let recordGIF = Self("recordGIF")
    static let pauseRecording = Self("pauseRecording", initial: .init(.p, modifiers: [.option, .shift]))
    static let toggleCameraFullFrame = Self("toggleCameraFullFrame")
    static let togglePins = Self("togglePins")
    static let closeAllPins = Self("closeAllPins")
    static let restoreQuickAccess = Self("restoreQuickAccess")
    /// Held only while a scrolling capture's bar is up: Return starts or finishes it, Escape cancels it.
    static let scrollCaptureConfirm = Self("scrollCaptureConfirm", initial: .init(.return))
    static let scrollCaptureEnter = Self("scrollCaptureEnter", initial: .init(.keypadEnter))
    static let scrollCaptureCancel = Self("scrollCaptureCancel", initial: .init(.escape))
    static let toggleQuickAccess = Self("toggleQuickAccess")
    static let saveAllQuickAccess = Self("saveAllQuickAccess")
    static let closeAllQuickAccess = Self("closeAllQuickAccess")
}

enum Hotkeys {
    enum Group: CaseIterable {
        case capture, areaThen, record, quickAccess, pins

        var title: String {
            switch self {
            case .capture: "Screenshots"
            case .areaThen: "Capture Area and\u{2026}"
            case .record: "Recording"
            case .quickAccess: "Quick Access"
            case .pins: "Pinned Screenshots"
            }
        }
    }

    struct Binding {
        let title: String
        let name: KeyboardShortcuts.Name
        let action: AppAction
        let group: Group
    }

    static let bindings: [Binding] = [
        Binding(title: "Capture Area", name: .captureArea, action: .captureArea, group: .capture),
        Binding(title: "Capture Window", name: .captureWindow, action: .captureWindow, group: .capture),
        Binding(title: "Capture Full Screen", name: .captureFullscreen, action: .captureFullscreen, group: .capture),
        Binding(title: "Capture Previous Area", name: .capturePreviousArea, action: .capturePreviousArea, group: .capture),
        Binding(title: "Scrolling Capture", name: .captureScrolling, action: .captureScrolling, group: .capture),
        Binding(title: "Capture Text", name: .captureText, action: .captureText, group: .capture),
        Binding(title: "Capture Text Without Line Breaks", name: .captureTextWithoutLineBreaks, action: .captureTextWithoutLineBreaks, group: .capture),
        Binding(title: "All-in-One", name: .allInOne, action: .allInOne, group: .capture),
        Binding(title: "Self-Timer", name: .selfTimer, action: .selfTimer(seconds: nil), group: .capture),
        Binding(title: "Copy", name: .captureAreaCopy, action: .captureAreaThen(.copy), group: .areaThen),
        Binding(title: "Save", name: .captureAreaSave, action: .captureAreaThen(.save), group: .areaThen),
        Binding(title: "Annotate", name: .captureAreaAnnotate, action: .captureAreaThen(.annotate), group: .areaThen),
        Binding(title: "Pin", name: .captureAreaPin, action: .captureAreaThen(.pin), group: .areaThen),
        Binding(title: "Record Screen", name: .recordScreen, action: .recordScreen, group: .record),
        Binding(title: "Record GIF", name: .recordGIF, action: .recordGIF, group: .record),
        Binding(title: "Pause or Resume Recording", name: .pauseRecording, action: .togglePauseRecording, group: .record),
        Binding(title: "Switch Camera to Full Frame or Bubble", name: .toggleCameraFullFrame, action: .toggleCameraFullFrame, group: .record),
        Binding(title: "Restore Closed Thumbnail", name: .restoreQuickAccess, action: .restoreQuickAccess, group: .quickAccess),
        Binding(title: "Show or Hide Thumbnails", name: .toggleQuickAccess, action: .toggleQuickAccess, group: .quickAccess),
        Binding(title: "Save All Thumbnails", name: .saveAllQuickAccess, action: .saveAllQuickAccess, group: .quickAccess),
        Binding(title: "Close All Thumbnails", name: .closeAllQuickAccess, action: .closeAllQuickAccess, group: .quickAccess),
        Binding(title: "Show or Hide Pins", name: .togglePins, action: .togglePins, group: .pins),
        Binding(title: "Close All Pins", name: .closeAllPins, action: .closeAllPins, group: .pins),
    ]

    static func bindings(in group: Group) -> [Binding] {
        bindings.filter { $0.group == group }
    }

    static func register() {
        for binding in bindings {
            KeyboardShortcuts.onKeyDown(for: binding.name) {
                AppCoordinator.shared.perform(binding.action, userInitiated: true)
            }
        }
        setPauseHotkeyActive(false)
        setCameraHotkeyActive(false)
        KeyboardShortcuts.onKeyDown(for: .scrollCaptureConfirm) { ScrollCaptureController.shared.handle(.confirm) }
        KeyboardShortcuts.onKeyDown(for: .scrollCaptureEnter) { ScrollCaptureController.shared.handle(.confirm) }
        KeyboardShortcuts.onKeyDown(for: .scrollCaptureCancel) { ScrollCaptureController.shared.handle(.cancel) }
        setScrollCaptureKeysActive(false)
    }

    private static let scrollCaptureKeys: [KeyboardShortcuts.Name] = [.scrollCaptureConfirm, .scrollCaptureEnter, .scrollCaptureCancel]

    /// Return and Escape belong to the scrolling capture only while its bar is up, so they type normally the rest
    /// of the time. Quiet launches never take them, so a test copy can't swallow keys meant for another app.
    static func setScrollCaptureKeysActive(_ active: Bool) {
        guard !QuietMode.isolated else { return }
        if active {
            KeyboardShortcuts.enable(scrollCaptureKeys)
        } else {
            KeyboardShortcuts.disable(scrollCaptureKeys)
        }
    }

    /// Like the pause shortcut, the camera shortcut only holds its keys while the camera is on screen.
    static func setCameraHotkeyActive(_ active: Bool) {
        if active {
            KeyboardShortcuts.enable(.toggleCameraFullFrame)
        } else {
            KeyboardShortcuts.disable(.toggleCameraFullFrame)
        }
    }

    /// The pause shortcut only holds its keys while a recording runs, so they type normally the rest of the time.
    static func setPauseHotkeyActive(_ active: Bool) {
        if active {
            KeyboardShortcuts.enable(.pauseRecording)
        } else {
            KeyboardShortcuts.disable(.pauseRecording)
        }
    }
}
