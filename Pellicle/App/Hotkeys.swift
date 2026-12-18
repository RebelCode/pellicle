import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let captureArea = Self("captureArea", initial: .init(.four, modifiers: [.option, .shift]))
    static let captureFullscreen = Self("captureFullscreen", initial: .init(.three, modifiers: [.option, .shift]))
    static let captureWindow = Self("captureWindow", initial: .init(.five, modifiers: [.option, .shift]))
    static let capturePreviousArea = Self("capturePreviousArea", initial: .init(.six, modifiers: [.option, .shift]))
    static let captureText = Self("captureText", initial: .init(.two, modifiers: [.option, .shift]))
    static let recordScreen = Self("recordScreen", initial: .init(.r, modifiers: [.option, .shift]))
    static let captureScrolling = Self("captureScrolling", initial: .init(.s, modifiers: [.option, .shift]))
    static let recordGIF = Self("recordGIF")
    static let restoreQuickAccess = Self("restoreQuickAccess")
}

enum Hotkeys {
    struct Binding {
        let title: String
        let name: KeyboardShortcuts.Name
        let action: AppAction
    }

    static let bindings: [Binding] = [
        Binding(title: "Capture Area", name: .captureArea, action: .captureArea),
        Binding(title: "Capture Window", name: .captureWindow, action: .captureWindow),
        Binding(title: "Capture Fullscreen", name: .captureFullscreen, action: .captureFullscreen),
        Binding(title: "Capture Previous Area", name: .capturePreviousArea, action: .capturePreviousArea),
        Binding(title: "Scrolling Capture", name: .captureScrolling, action: .captureScrolling),
        Binding(title: "Capture Text", name: .captureText, action: .captureText),
        Binding(title: "Record Screen", name: .recordScreen, action: .recordScreen),
        Binding(title: "Record GIF", name: .recordGIF, action: .recordGIF),
    ]

    static let quickAccessBindings: [Binding] = [
        Binding(title: "Restore Closed Thumbnail", name: .restoreQuickAccess, action: .restoreQuickAccess),
    ]

    static func register() {
        for binding in bindings + quickAccessBindings {
            KeyboardShortcuts.onKeyDown(for: binding.name) {
                AppCoordinator.shared.perform(binding.action, userInitiated: true)
            }
        }
    }
}
