import AppKit
import KeyboardShortcuts

final class StatusItemController {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let unlockItem = menuItem(title: "Unlock Pinned Screenshots") {
        PinController.shared.unlockAll()
    }
    private var mainMenu: NSMenu?
    private var stopMenu: NSMenu?
    private var stopAction: MenuAction?
    private var isShowingRecording = false

    init() {
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Pellicle")
            image?.isTemplate = true
            button.image = image
        }
        let menu = makeMenu()
        mainMenu = menu
        statusItem.menu = menu
        stopMenu = makeStopMenu()
        observeVisibility()
        observeLocks()
        observeRecording()
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        for binding in Hotkeys.bindings {
            let item = menuItem(title: binding.title) {
                AppCoordinator.shared.perform(binding.action, userInitiated: true)
            }
            item.setShortcut(for: binding.name)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(menuItem(title: "Open File to Annotate…") {
            AppCoordinator.shared.perform(.openFile(nil), userInitiated: true)
        })
        menu.addItem(menuItem(title: "History") {
            AppCoordinator.shared.perform(.openHistory, userInitiated: true)
        })
        for binding in Hotkeys.quickAccessBindings {
            let item = menuItem(title: binding.title) {
                AppCoordinator.shared.perform(binding.action, userInitiated: true)
            }
            item.setShortcut(for: binding.name)
            menu.addItem(item)
        }
        unlockItem.isHidden = true
        menu.addItem(unlockItem)
        let settingsItem = menuItem(title: "Settings…") {
            AppCoordinator.shared.perform(.openSettings, userInitiated: true)
        }
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(menuItem(title: "About Pellicle") {
            NSApp.activate()
            AboutWindowController.show()
        })
        let quitItem = menuItem(title: "Quit Pellicle") {
            NSApp.terminate(nil)
        }
        quitItem.keyEquivalent = "q"
        menu.addItem(quitItem)
        return menu
    }

    private func observeLocks() {
        withObservationTracking {
            unlockItem.isHidden = PinController.shared.lockedCount == 0
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeLocks() }
        }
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
            statusItem.menu = mainMenu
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

private final class MenuAction: NSObject {
    let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    @objc func run() {
        handler()
    }
}

private func menuItem(title: String, handler: @escaping () -> Void) -> NSMenuItem {
    let action = MenuAction(handler)
    let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
    item.target = action
    item.representedObject = action
    return item
}
