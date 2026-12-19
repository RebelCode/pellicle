import AppKit
import KeyboardShortcuts
import Recording

final class StatusItemController {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let statusMenu = StatusMenu()
    private var stopAction: MenuAction?
    private var isShowingRecording = false

    init() {
        statusItem.button?.image = StatusIcon.image(.idle)
        statusItem.menu = statusMenu.menu
        observeVisibility()
        observeRecording()
    }

    private func makeRecordingMenu() -> NSMenu {
        let controller = RecordingController.shared
        let menu = NSMenu()
        menu.addItem(menuItem(title: "Stop Recording") { controller.stop() })
        if controller.state == .paused {
            menu.addItem(menuItem(title: "Resume Recording") { controller.resume() })
        } else {
            menu.addItem(menuItem(title: "Pause Recording") { controller.pause() })
        }
        menu.addItem(menuItem(title: "Restart Recording") { controller.restart() })
        menu.addItem(.separator())
        menu.addItem(menuItem(title: "Discard Recording") { controller.discard() })
        return menu
    }

    private func observeRecording() {
        let controller = RecordingController.shared
        let (isRecording, isPaused, seconds) = withObservationTracking {
            (controller.isCapturing, controller.state == .paused, controller.elapsedSeconds)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeRecording() }
        }
        applyRecording(isRecording, paused: isPaused, seconds: seconds)
    }

    /// While recording, the item shows a red stop mark with the elapsed time, orange pause bars while paused.
    /// A click stops, and a right-click or control-click opens a menu to pause, restart or discard.
    private func applyRecording(_ isRecording: Bool, paused: Bool, seconds: Int) {
        guard let button = statusItem.button else { return }
        if isRecording {
            if !isShowingRecording {
                isShowingRecording = true
                statusItem.menu = nil
                statusItem.length = NSStatusItem.variableLength
                let action = MenuAction { [weak self] in self?.recordingItemClicked() }
                stopAction = action
                button.target = action
                button.action = #selector(MenuAction.run)
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                button.imagePosition = .imageLeading
            }
            button.image = StatusIcon.image(paused ? .paused : .recording)
            button.attributedTitle = NSAttributedString(
                string: " " + RecordingClock.format(TimeInterval(seconds)),
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium),
                    .foregroundColor: paused ? NSColor.secondaryLabelColor : NSColor.labelColor,
                ]
            )
            button.setAccessibilityLabel(paused ? "Recording paused" : "Recording")
        } else if isShowingRecording {
            isShowingRecording = false
            button.target = nil
            button.action = nil
            button.attributedTitle = NSAttributedString(string: "")
            button.title = ""
            button.image = StatusIcon.image(.idle)
            button.imagePosition = .imageOnly
            statusItem.length = NSStatusItem.squareLength
            statusItem.menu = statusMenu.menu
            stopAction = nil
        }
    }

    private func recordingItemClicked() {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        guard wantsMenu, let button = statusItem.button else {
            RecordingController.shared.stop()
            return
        }
        statusItem.menu = makeRecordingMenu()
        button.performClick(nil)
        statusItem.menu = nil
    }

    private func observeVisibility() {
        withObservationTracking {
            statusItem.isVisible = SettingsStore.shared.showMenuBarIcon
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeVisibility() }
        }
    }
}
