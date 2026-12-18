import AppKit
import KeyboardShortcuts

final class StatusItemController {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let statusMenu = StatusMenu()
    private var stopMenu: NSMenu?
    private var stopAction: MenuAction?
    private var isShowingRecording = false

    init() {
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Pellicle")
            image?.isTemplate = true
            button.image = image
        }
        statusItem.menu = statusMenu.menu
        stopMenu = makeStopMenu()
        observeVisibility()
        observeRecording()
    }

    private func makeStopMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(menuItem(title: "Stop Recording") {
            RecordingController.shared.stop()
        })
        return menu
    }

    private func observeRecording() {
        let controller = RecordingController.shared
        let (isRecording, seconds) = withObservationTracking {
            (controller.state == .recording, controller.elapsedSeconds)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeRecording() }
        }
        applyRecording(isRecording, seconds: seconds)
    }

    /// While recording, the item shows a red stop symbol with the elapsed time. A click stops,
    /// and a right-click or control-click opens a menu with Stop Recording.
    private func applyRecording(_ isRecording: Bool, seconds: Int) {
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
                button.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: "Stop Recording")?
                    .withSymbolConfiguration(.init(paletteColors: [.systemRed]))
                button.imagePosition = .imageLeading
            }
            button.attributedTitle = NSAttributedString(
                string: String(format: " %02d:%02d", seconds / 60, seconds % 60),
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor]
            )
        } else if isShowingRecording {
            isShowingRecording = false
            button.target = nil
            button.action = nil
            button.attributedTitle = NSAttributedString(string: "")
            button.title = ""
            let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Pellicle")
            image?.isTemplate = true
            button.image = image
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
        statusItem.menu = stopMenu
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
