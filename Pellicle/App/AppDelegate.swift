import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "appearance") {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        if let launchURL = (arguments["pellicleURL"] as? String).flatMap(URL.init(string:)) {
            DispatchQueue.main.async { URLRouter.handle(launchURL, trusted: true) }
        }
        #endif
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        statusItem = StatusItemController()
        Hotkeys.register()
        OutputService.shared.deleteOldCacheFiles()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            URLRouter.handle(url, trusted: false)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !SettingsStore.shared.showMenuBarIcon {
            AppCoordinator.shared.perform(.openSettings, userInitiated: true)
        }
        return false
    }
}
