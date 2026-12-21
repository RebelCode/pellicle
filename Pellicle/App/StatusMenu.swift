import AppKit
import KeyboardShortcuts
import Utilities

/// The menu bar menu. Recent captures and pin controls are rebuilt each time the menu opens; the recent captures'
/// pictures start loading then, so they are in by the time the submenu opens.
final class StatusMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    private let recentMenu = NSMenu()
    private let recentItem = NSMenuItem(title: "Recent Captures", action: nil, keyEquivalent: "")
    private let pinsMenu = NSMenu()
    private let pinsItem = NSMenuItem(title: "Pinned Screenshots", action: nil, keyEquivalent: "")
    private let thumbnailsMenu = NSMenu()
    private let thumbnailsItem = NSMenuItem(title: "Thumbnails", action: nil, keyEquivalent: "")
    private let timerMenu = NSMenu()
    private var clipboardItem: NSMenuItem?
    private var desktopItem: NSMenuItem?
    private let previews = RecentPreviews()
    /// The items showing each recent capture, which take its picture once it has loaded.
    private var previewItems: [UUID: [NSMenuItem]] = [:]
    private let updateItem = NSMenuItem(title: "Check for Updates\u{2026}", action: nil, keyEquivalent: "")
    private static let recentLimit = 8

    override init() {
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        // Rebuilt again as it opens, in case History finished loading after the menu did.
        recentMenu.delegate = self
        for group in [Hotkeys.Group.capture, .record] {
            if group != .capture { menu.addItem(.separator()) }
            menu.addItem(.sectionHeader(title: group.title))
            // Pause lives in the recording menu the status item swaps in while a recording runs.
            for binding in Hotkeys.bindings(in: group) where binding.name != .selfTimer && binding.name != .pauseRecording
                && binding.name != .captureTextWithoutLineBreaks {
                let item = menuItem(title: binding.title) {
                    AppCoordinator.shared.perform(binding.action, userInitiated: true)
                }
                item.setShortcut(for: binding.name)
                menu.addItem(item)
            }
            if group == .capture {
                let timerItem = NSMenuItem(title: "Self-Timer", action: nil, keyEquivalent: "")
                timerItem.submenu = timerMenu
                menu.addItem(timerItem)
                let thenItem = NSMenuItem(title: Hotkeys.Group.areaThen.title, action: nil, keyEquivalent: "")
                let thenMenu = NSMenu()
                for binding in Hotkeys.bindings(in: .areaThen) {
                    let item = menuItem(title: binding.title) {
                        AppCoordinator.shared.perform(binding.action, userInitiated: true)
                    }
                    item.setShortcut(for: binding.name)
                    thenMenu.addItem(item)
                }
                thenItem.submenu = thenMenu
                menu.addItem(thenItem)
            }
        }
        menu.addItem(.separator())
        recentItem.submenu = recentMenu
        menu.addItem(recentItem)
        menu.addItem(menuItem(title: "History\u{2026}") {
            AppCoordinator.shared.perform(.openHistory, userInitiated: true)
        })
        menu.addItem(.separator())
        let openItem = menuItem(title: "Open Image to Annotate\u{2026}") {
            AppCoordinator.shared.perform(.openFile(nil), userInitiated: true)
        }
        menu.addItem(openItem)
        let clipboardItem = menuItem(title: "Open from Clipboard") {
            AppCoordinator.shared.perform(.openClipboard, userInitiated: true)
        }
        menu.addItem(clipboardItem)
        self.clipboardItem = clipboardItem
        // Restore lives at the top level; the rest of the group waits in a submenu shown while thumbnails are up.
        for binding in Hotkeys.bindings(in: .quickAccess) where binding.name == .restoreQuickAccess {
            let item = menuItem(title: binding.title) {
                AppCoordinator.shared.perform(binding.action, userInitiated: true)
            }
            item.setShortcut(for: binding.name)
            menu.addItem(item)
        }
        thumbnailsItem.submenu = thumbnailsMenu
        menu.addItem(thumbnailsItem)
        pinsItem.submenu = pinsMenu
        menu.addItem(pinsItem)
        menu.addItem(.separator())
        let desktopItem = menuItem(title: "Hide Desktop Icons") { DesktopCover.shared.toggle() }
        desktopItem.toolTip = "Covers the icons and widgets on the desktop with its picture until you turn this off"
        menu.addItem(desktopItem)
        self.desktopItem = desktopItem
        menu.addItem(.separator())
        menu.addItem(menuItem(title: "About Pellicle") {
            NSApp.activate()
            AboutWindowController.show()
        })
        let updateAction = MenuAction { Updater.shared.checkForUpdates() }
        updateItem.target = updateAction
        updateItem.action = #selector(MenuAction.run)
        updateItem.representedObject = updateAction
        menu.addItem(updateItem)
        menu.addItem(.separator())
        let settingsItem = menuItem(title: "Settings\u{2026}") {
            AppCoordinator.shared.perform(.openSettings, userInitiated: true)
        }
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        let quitItem = menuItem(title: "Quit Pellicle") {
            NSApp.terminate(nil)
        }
        quitItem.keyEquivalent = "q"
        menu.addItem(quitItem)
        refresh()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === recentMenu {
            rebuildRecent()
        } else {
            refresh()
        }
    }

    private func refresh() {
        clipboardItem?.isEnabled = ClipboardImage.isAvailable()
        desktopItem?.state = DesktopCover.shared.isOn ? .on : .off
        rebuildTimer()
        rebuildRecent()
        rebuildThumbnails()
        rebuildPins()
        refreshUpdateItem()
    }

    private func refreshUpdateItem() {
        let updater = Updater.shared
        updateItem.isEnabled = updater.canCheck
        updateItem.title = updater.waitingVersion == nil ? "Check for Updates\u{2026}" : "Update Available\u{2026}"
        updateItem.subtitle = updater.waitingVersion.map { "Version \($0)" }
    }

    private func rebuildThumbnails() {
        let quickAccess = QuickAccessController.shared
        thumbnailsItem.isHidden = quickAccess.count == 0
        thumbnailsMenu.removeAllItems()
        let noun = quickAccess.count == 1 ? "Thumbnail" : "Thumbnails"
        let toggle = menuItem(title: quickAccess.isHidden ? "Show \(noun)" : "Hide \(noun)") { QuickAccessController.shared.toggleHidden() }
        toggle.setShortcut(for: .toggleQuickAccess)
        thumbnailsMenu.addItem(toggle)
        let save = menuItem(title: quickAccess.count == 1 ? "Save Thumbnail" : "Save All Thumbnails") { QuickAccessController.shared.saveAll() }
        save.setShortcut(for: .saveAllQuickAccess)
        thumbnailsMenu.addItem(save)
        let close = menuItem(title: quickAccess.count == 1 ? "Close Thumbnail" : "Close All Thumbnails") { QuickAccessController.shared.closeAll() }
        close.setShortcut(for: .closeAllQuickAccess)
        thumbnailsMenu.addItem(close)
        thumbnailsItem.title = quickAccess.count == 1 ? "1 Thumbnail" : "\(quickAccess.count) Thumbnails"
    }

    /// One item per delay, with the length set in Settings among them; the one picked last is ticked and carries
    /// the Self-Timer shortcut. Other Length opens Settings, where any length up to 99 seconds can be typed.
    private func rebuildTimer() {
        timerMenu.removeAllItems()
        let current = SettingsStore.shared.selfTimerSeconds
        for seconds in SelfTimer.choices(including: current) {
            let item = menuItem(title: seconds == 1 ? "1 Second" : "\(seconds) Seconds") {
                SettingsStore.shared.selfTimerSeconds = seconds
                AppCoordinator.shared.perform(.selfTimer(seconds: seconds), userInitiated: true)
            }
            item.state = seconds == current ? .on : .off
            if seconds == current { item.setShortcut(for: .selfTimer) }
            timerMenu.addItem(item)
        }
        timerMenu.addItem(.separator())
        timerMenu.addItem(menuItem(title: "Other Length\u{2026}") {
            AppCoordinator.shared.activate(if: true)
            SettingsWindowController.show(tab: .capture)
        })
    }

    private func rebuildRecent() {
        recentMenu.removeAllItems()
        previewItems = [:]
        let store = HistoryStore.shared
        store.load()
        let records = Array(store.records.prefix(Self.recentLimit))
        if SettingsStore.shared.historyLimit == 0 {
            recentMenu.addItem(disabled("History is off"))
        } else if !store.isLoaded {
            recentMenu.addItem(disabled("Loading\u{2026}"))
        } else if records.isEmpty {
            recentMenu.addItem(disabled("No captures yet"))
        } else {
            previews.prefetch(records)
            let now = Date.now
            for record in records {
                let item = menuItem(title: HistoryCaption.kind(of: record)) { Self.open(record) }
                item.subtitle = HistoryCaption.menuDetail(for: record, now: now)
                let reveal = menuItem(title: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([HistoryStore.shared.fileURL(for: record)])
                }
                reveal.subtitle = item.subtitle
                reveal.isAlternate = true
                reveal.keyEquivalentModifierMask = .option
                let image = previews.image(for: record) { [weak self] image in
                    self?.previewItems[record.id]?.forEach { $0.image = image }
                }
                item.image = image
                reveal.image = image
                previewItems[record.id] = [item, reveal]
                recentMenu.addItem(item)
                recentMenu.addItem(reveal)
            }
        }
        recentMenu.addItem(.separator())
        recentMenu.addItem(menuItem(title: "Open History\u{2026}") {
            AppCoordinator.shared.perform(.openHistory, userInitiated: true)
        })
    }

    private func rebuildPins() {
        let pins = PinController.shared
        pinsItem.isHidden = pins.count == 0
        pinsMenu.removeAllItems()
        let noun = pins.count == 1 ? "Pin" : "Pins"
        let toggle = menuItem(title: pins.areHidden ? "Show \(noun)" : "Hide \(noun)") { PinController.shared.toggleHidden() }
        toggle.setShortcut(for: .togglePins)
        pinsMenu.addItem(toggle)
        let close = menuItem(title: pins.count == 1 ? "Close Pin" : "Close All Pins") { PinController.shared.closeAll() }
        close.setShortcut(for: .closeAllPins)
        pinsMenu.addItem(close)
        if pins.lockedCount > 0 {
            pinsMenu.addItem(.separator())
            pinsMenu.addItem(menuItem(title: pins.lockedCount == 1 ? "Unlock Pin" : "Unlock \(pins.lockedCount) Pins") {
                PinController.shared.unlockAll()
            })
        }
        pinsItem.title = pins.count == 1 ? "1 Pinned Screenshot" : "\(pins.count) Pinned Screenshots"
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private static func open(_ record: HistoryRecord) {
        let store = HistoryStore.shared
        switch record.kind {
        case .image:
            guard let capture = store.capture(for: record) else { return HUD.show("The capture's file is missing", symbol: "exclamationmark.triangle") }
            AppCoordinator.shared.perform(.annotate(capture), userInitiated: true)
        case .video where record.isGIF:
            NSWorkspace.shared.open(store.fileURL(for: record))
        case .video:
            AppCoordinator.shared.perform(.editVideo(store.fileURL(for: record), createdAt: record.createdAt), userInitiated: true)
        }
    }

    #if DEBUG
    /// The Recent Captures submenu as it is rebuilt on opening.
    func debugRecentItems() -> [NSMenuItem] {
        rebuildRecent()
        return recentMenu.items
    }

    func debugPicture(for record: HistoryRecord) -> CGImage? {
        previews.debugPicture(for: record)
    }

    /// The menu as indented text, for checking its structure without opening it.
    func describe() -> String {
        refresh()
        return Self.describe(menu, depth: 0)
    }

    private static func describe(_ menu: NSMenu, depth: Int) -> String {
        menu.items.filter { !$0.isHidden }.map { item -> String in
            let indent = String(repeating: "    ", count: depth)
            if item.isSeparatorItem { return indent + "---" }
            if item.isSectionHeader { return indent + "[\(item.title)]" }
            var line = indent + item.title
            if let subtitle = item.subtitle { line += " / \(subtitle)" }
            if !item.keyEquivalent.isEmpty {
                line += "  \(item.keyEquivalentModifierMask.symbols)\(item.keyEquivalent.uppercased())"
            }
            if item.isAlternate { line += "  (option)" }
            if item.state == .on { line += "  (on)" }
            if !item.isEnabled { line += "  (disabled)" }
            if item.image != nil { line += "  [image]" }
            if let submenu = item.submenu { line += "\n" + describe(submenu, depth: depth + 1) }
            return line
        }.joined(separator: "\n")
    }
    #endif
}

#if DEBUG
private extension NSEvent.ModifierFlags {
    var symbols: String {
        [(NSEvent.ModifierFlags.control, "\u{2303}"), (.option, "\u{2325}"), (.shift, "\u{21E7}"), (.command, "\u{2318}")]
            .filter { contains($0.0) }.map(\.1).joined()
    }
}
#endif

final class MenuAction: NSObject {
    let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    @objc func run() {
        handler()
    }
}

func menuItem(title: String, handler: @escaping () -> Void) -> NSMenuItem {
    let action = MenuAction(handler)
    let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
    item.target = action
    item.representedObject = action
    return item
}