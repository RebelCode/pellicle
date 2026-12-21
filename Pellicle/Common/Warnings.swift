import AppKit

/// Confirmations that someone can turn off with Don’t Ask Again; Settings › General brings them all back.
enum Warning: String, CaseIterable {
    case discardRecording
    case restartRecording
    case quitWhileRecording
    case moveToTrash
}

enum Warnings {
    /// Warnings currently turned off, in a fixed order.
    static var suppressed: [Warning] {
        let names = Set(SettingsStore.shared.suppressedWarnings)
        return Warning.allCases.filter { names.contains($0.rawValue) }
    }

    static func isSuppressed(_ warning: Warning) -> Bool {
        SettingsStore.shared.suppressedWarnings.contains(warning.rawValue)
    }

    /// Asks before going ahead, unless the warning was turned off; true to go ahead. Ticking Don’t Ask Again
    /// only sticks when the answer is to go ahead, the way macOS does it.
    static func confirm(_ warning: Warning, message: String, detail: String, action: String) -> Bool {
        guard !isSuppressed(warning) else { return true }
        #if DEBUG
        if let answer = debugAnswer {
            debugAsked.append(warning)
            if answer, debugTickSuppression { suppress(warning) }
            return answer
        }
        #endif
        let alert = makeAlert(message: message, detail: detail, action: action)
        NSApp.activate()
        let goAhead = alert.runModal() == .alertFirstButtonReturn
        if goAhead, alert.suppressionButton?.state == .on { suppress(warning) }
        return goAhead
    }

    static func resetAll() {
        SettingsStore.shared.suppressedWarnings = []
    }

    private static func suppress(_ warning: Warning) {
        guard !isSuppressed(warning) else { return }
        SettingsStore.shared.suppressedWarnings.append(warning.rawValue)
    }

    static func makeAlert(message: String, detail: String, action: String) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: action).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don’t ask again"
        return alert
    }

    #if DEBUG
    /// Answers every confirmation without showing it, for the self-tests.
    static var debugAnswer: Bool?
    static var debugTickSuppression = false
    static var debugAsked: [Warning] = []
    #endif
}
