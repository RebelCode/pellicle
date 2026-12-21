import AppKit
import ObjectiveC
import OSLog

/// Debug builds launched with `-pellicleQuiet YES` stay out of the way of whoever is using the Mac:
/// the app never activates or takes key, every window sits at normal level behind other apps' windows,
/// no hotkeys or menu bar icon are registered, and settings, history and caches live in a scratch folder
/// so a copy running beside the installed app never touches its state.
enum QuietMode {
    nonisolated static let isOn: Bool = {
        #if DEBUG
        let value = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["pellicleQuiet"]
        return ["yes", "1", "true"].contains("\(value ?? "")".lowercased())
        #else
        return false
        #endif
    }()

    /// `-pellicleIsolated YES` keeps the state, hotkeys and menu bar icon of a quiet launch but leaves windows
    /// and key handling as they are, so keyboard focus, window levels and system panels behave as in a real run.
    /// Only app activation is withheld, so a check on a busy Mac never pulls focus.
    nonisolated static let isIsolatedOnly: Bool = {
        #if DEBUG
        let value = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["pellicleIsolated"]
        return ["yes", "1", "true"].contains("\(value ?? "")".lowercased())
        #else
        return false
        #endif
    }()

    nonisolated static var isolated: Bool { isOn || isIsolatedOnly }

    /// Per-process folder in the temporary directory, standing in for Application Support, Caches and preferences.
    nonisolated static let container: URL? = {
        guard isolated else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-quiet-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// `-pellicleLiveOverlay YES` lets the area overlay go up for real, at its own level, for checks that read it off
    /// the display. It still never takes key or the mouse, and the app still never activates.
    nonisolated static let liveOverlay: Bool = {
        #if DEBUG
        let value = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["pellicleLiveOverlay"]
        return isOn && ["yes", "1", "true"].contains("\(value ?? "")".lowercased())
        #else
        return false
        #endif
    }()

    /// Windows a live check puts on screen for real, alongside the overlay.
    static let liveWindow = NSUserInterfaceItemIdentifier("pellicle.live-check")

    nonisolated static func directory(_ name: String) -> URL? {
        container?.appendingPathComponent(name, isDirectory: true)
    }

    /// Settings storage: preferences.plist inside the container in quiet mode, the app's own domain otherwise.
    static var settingsDefaults: UserDefaults {
        guard let container else { return .standard }
        let path = container.appendingPathComponent("preferences").path
        guard let defaults = UserDefaults(suiteName: path) else {
            fatalError("Quiet mode couldn't open preferences at \(path)")
        }
        return defaults
    }

    static func install() {
        #if DEBUG
        guard isolated else { return }
        swap(NSApplication.self, "activate", "quiet_activate")
        swap(NSApplication.self, "activateIgnoringOtherApps:", "quiet_activateIgnoringOtherApps:")
        swap(NSRunningApplication.self, "activateWithOptions:", "quiet_activateWithOptions:")
        guard isOn else {
            Logger.pellicle.info("Isolated mode on, state in \(container?.path ?? "", privacy: .public)")
            return
        }
        swap(NSWindow.self, "orderFront:", "quiet_orderFront:")
        swap(NSWindow.self, "orderFrontRegardless", "quiet_orderFrontRegardless")
        swap(NSWindow.self, "makeKeyAndOrderFront:", "quiet_makeKeyAndOrderFront:")
        swap(NSWindow.self, "makeKeyWindow", "quiet_makeKeyWindow")
        swap(NSWindow.self, "setLevel:", "quiet_setLevel:")
        Logger.pellicle.info("Quiet mode on, state in \(container?.path ?? "", privacy: .public)")
        #endif
    }

    #if DEBUG
    /// Every activation the app asked for, and whether an area overlay was on screen at that moment, for the self-tests.
    private(set) static var focusRequests: [(request: String, overlayShown: Bool)] = []

    fileprivate static func recordFocus(_ request: String) {
        focusRequests.append((request, NSApp.windows.contains { $0 is OverlayPanel && $0.isVisible }))
    }

    /// Shows a window without putting it over anything: child windows stay just above their parent,
    /// everything else goes to the back of the normal level, where screencapture -l still sees it.
    fileprivate static func sendBack(_ window: NSWindow) {
        window.isRestorable = false
        if liveOverlay, window is OverlayPanel || window.identifier == liveWindow {
            window.ignoresMouseEvents = true
            window.quiet_orderFrontRegardless()
            return
        }
        window.level = .normal
        if let parent = window.parent {
            window.order(.above, relativeTo: parent.windowNumber)
        } else {
            window.orderBack(nil)
        }
    }

    private static func swap(_ type: AnyClass, _ original: String, _ replacement: String) {
        guard let originalMethod = class_getInstanceMethod(type, NSSelectorFromString(original)),
              let replacementMethod = class_getInstanceMethod(type, NSSelectorFromString(replacement)) else {
            Logger.pellicle.error("Quiet mode couldn't replace \(original, privacy: .public)")
            return
        }
        method_exchangeImplementations(originalMethod, replacementMethod)
    }
    #endif
}

#if DEBUG
// After the swap each quiet_ selector runs AppKit's original implementation, so quiet_setLevel calling
// itself sets the level for real.
fileprivate extension NSWindow {
    @objc func quiet_orderFront(_ sender: Any?) { QuietMode.sendBack(self) }
    @objc dynamic func quiet_orderFrontRegardless() { QuietMode.sendBack(self) }
    @objc func quiet_makeKeyAndOrderFront(_ sender: Any?) { QuietMode.sendBack(self) }
    @objc func quiet_makeKeyWindow() {}
    @objc dynamic func quiet_setLevel(_ level: Int) {
        let live = QuietMode.liveOverlay && (self is OverlayPanel || identifier == QuietMode.liveWindow)
        quiet_setLevel(live ? level : NSWindow.Level.normal.rawValue)
    }
}

fileprivate extension NSApplication {
    @objc func quiet_activate() { QuietMode.recordFocus("activate") }
    @objc func quiet_activateIgnoringOtherApps(_ flag: Bool) {}
}

fileprivate extension NSRunningApplication {
    @objc(quiet_activateWithOptions:) nonisolated func quiet_activate(options: UInt) -> Bool {
        MainActor.assumeIsolated { QuietMode.recordFocus("hand back") }
        return false
    }
}
#endif
