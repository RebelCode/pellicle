import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let launchURL = UserDefaults.standard.string(forKey: "pellicleURL").flatMap(URL.init(string:)) {
            DispatchQueue.main.async { URLRouter.handle(launchURL) }
        }
        #endif
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        statusItem = StatusItemController()
        Hotkeys.register()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(URLRouter.handle)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !SettingsStore.shared.showMenuBarIcon {
            AppCoordinator.shared.perform(.openSettings, userInitiated: true)
        }
        return false
    }
}
