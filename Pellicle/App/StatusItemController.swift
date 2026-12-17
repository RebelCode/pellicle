import AppKit
import KeyboardShortcuts

final class StatusItemController {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    init() {
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Pellicle")
            image?.isTemplate = true
            button.image = image
        }
        statusItem.menu = makeMenu()
        observeVisibility()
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
        let settingsItem = menuItem(title: "Settings…") {
            AppCoordinator.shared.perform(.openSettings, userInitiated: true)
        }
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(menuItem(title: "About Pellicle") {
            NSApp.activate()
            NSApp.orderFrontStandardAboutPanel(nil)
        })
        let quitItem = menuItem(title: "Quit Pellicle") {
            NSApp.terminate(nil)
        }
        quitItem.keyEquivalent = "q"
        menu.addItem(quitItem)
        return menu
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
