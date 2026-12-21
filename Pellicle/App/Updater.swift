import AppKit
import Observation
import OSLog
import Sparkle

/// In-app updates through Sparkle, checking the GitHub release feed in Info.plist once a day.
/// Quiet mode and debug launches never start it, so a copy run for screenshots or self-tests stays off the
/// network and never writes the installed app's update settings.
@Observable
final class Updater: NSObject {
    static let shared = Updater()

    @ObservationIgnored private var controller: SPUStandardUpdaterController?

    /// Mirrors Sparkle's own setting, which it keeps in the app's defaults. Before Sparkle starts it only
    /// holds the value in memory.
    var checksAutomatically = true {
        didSet {
            guard let updater = controller?.updater, updater.automaticallyChecksForUpdates != checksAutomatically else { return }
            updater.automaticallyChecksForUpdates = checksAutomatically
        }
    }

    private(set) var lastChecked: Date?

    /// The version a scheduled check found while Pellicle was in the background, so the menu can point to it.
    private(set) var waitingVersion: String?

    var isRunning: Bool { controller != nil }

    static var isAllowed: Bool {
        #if DEBUG
        if QuietMode.isolated { return false }
        if UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["pellicleURL"] != nil { return false }
        #endif
        return true
    }

    func start() {
        guard Self.isAllowed, controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        controller.startUpdater()
        checksAutomatically = controller.updater.automaticallyChecksForUpdates
        refresh()
    }

    func refresh() {
        lastChecked = controller?.updater.lastUpdateCheckDate
    }

    /// False while Sparkle is downloading in the background; the menu item greys out then.
    var canCheck: Bool {
        guard let controller else { return true }
        return controller.updater.canCheckForUpdates
    }

    func checkForUpdates() {
        guard let controller else {
            Logger.pellicle.info("Update check skipped: the updater doesn't run in this launch")
            return
        }
        guard controller.updater.canCheckForUpdates else { return }
        NSApp.activate()
        controller.checkForUpdates(nil)
    }
}

extension Updater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        refresh()
    }
}

/// Pellicle lives in the menu bar, so a scheduled alert opens behind other windows instead of taking focus;
/// the menu's Check for Updates item turns into Update Available until it's seen.
extension Updater: SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        waitingVersion = state.userInitiated ? nil : update.displayVersionString
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        waitingVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        waitingVersion = nil
    }
}
