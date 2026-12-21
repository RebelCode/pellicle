import AppKit
import Annotation

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        LayerImages.allow(LayerPictures.directory)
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
        guard !QuietMode.isolated else { return }
        statusItem = StatusItemController()
        Hotkeys.register()
        OutputService.shared.deleteOldCacheFiles()
        ScreenAccess.shared.refresh()
        HistoryStore.shared.load()
        Task { await RecordingRecovery.recoverAll() }
        OnboardingWindowController.showIfNeeded()
        Updater.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        DesktopCover.shared.set(false)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.isFileURL {
                AppCoordinator.shared.perform(.openFile(url), userInitiated: true)
            } else {
                URLRouter.handle(url, trusted: false)
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard RecordingController.shared.isCapturing else { return .terminateNow }
        let quit = Warnings.confirm(
            .quitWhileRecording, message: "Quit while recording?",
            detail: "The recording in progress is deleted. Stop it first to keep it.", action: "Quit"
        )
        return quit ? .terminateNow : .terminateCancel
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppCoordinator.shared.perform(.openSettings, userInitiated: true)
        return false
    }
}
