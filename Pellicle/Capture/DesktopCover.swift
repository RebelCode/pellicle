import AppKit
import OSLog
import ScreenCaptureKit
import Utilities

/// Hides the desktop icons and widgets by covering them with a copy of the wallpaper: one window per display,
/// above the icons and widgets and below every app window. Nothing in the system changes, so quitting or a crash
/// brings the icons straight back and there's nothing to restore on the next launch.
final class DesktopCover {
    static let shared = DesktopCover()

    private(set) var isOn = false
    private var windows: [CoverWindow] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var refreshTimer: Timer?
    private var refreshTask: Task<Void, Never>?

    /// Widgets sit two levels above the icons; one more clears them both.
    static let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 3)
    /// Dynamic and time-of-day wallpapers change on their own, so the copy is retaken this often.
    private static let refreshInterval: TimeInterval = 300

    /// Kept in captures, so screenshots and recordings show the desktop as it looks: without the icons.
    var windowIDs: Set<CGWindowID> {
        Set(windows.filter(\.isVisible).map { CGWindowID($0.windowNumber) })
    }

    func toggle() {
        set(!isOn)
    }

    func set(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        on ? start() : stop()
        Logger.pellicle.info("Desktop icons \(on ? "hidden" : "shown", privacy: .public)")
    }

    private func start() {
        rebuildWindows()
        let app = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        observe(app, NSApplication.didChangeScreenParametersNotification, rebuild: true)
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification, rebuild: false)
        observe(workspace, NSWorkspace.didWakeNotification, rebuild: false)
        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { _ in
            MainActor.assumeIsolated { DesktopCover.shared.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func stop() {
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        refreshTimer?.invalidate()
        refreshTimer = nil
        refreshTask?.cancel()
        refreshTask = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }

    /// A new display arrangement needs new windows; a Space change or wake only a fresh copy of the picture.
    private func observe(_ center: NotificationCenter, _ name: Notification.Name, rebuild: Bool) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                if rebuild { DesktopCover.shared.rebuildWindows() } else { DesktopCover.shared.refresh() }
            }
        }
        observers.append((center, token))
    }

    private func rebuildWindows() {
        guard isOn else { return }
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map(CoverWindow.init(screen:))
        windows.forEach { $0.orderFrontRegardless() }
        refresh()
    }

    private func refresh() {
        guard isOn else { return }
        refreshTask?.cancel()
        let covers = windows
        refreshTask = Task {
            await Self.loadPictures(into: covers)
        }
    }

    /// Shows the wallpaper file straight away so a cover is never blank, then swaps in an exact copy of the
    /// picture the system draws, which also gets dynamic wallpapers and fitting options right.
    private static func loadPictures(into covers: [CoverWindow]) async {
        for cover in covers where !cover.hasPicture { cover.showWallpaperFile() }
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            Logger.pellicle.error("Desktop cover kept the wallpaper file: \(error.localizedDescription, privacy: .public)")
            return
        }
        let iconLayer = Int(CGWindowLevelForKey(.desktopIconWindow))
        let candidates = content.windows.map {
            WallpaperWindow.Candidate(id: $0.windowID, layer: $0.windowLayer, frame: $0.frame, isOnScreen: $0.isOnScreen)
        }
        for cover in covers {
            guard !Task.isCancelled else { return }
            let bounds = CGDisplayBounds(cover.displayID)
            guard let id = WallpaperWindow.pick(candidates, displayFrame: bounds, iconLayer: iconLayer),
                  let wallpaper = content.windows.first(where: { $0.windowID == id }) else { continue }
            let configuration = SCStreamConfiguration()
            configuration.width = Int((bounds.width * cover.backingScaleFactor).rounded())
            configuration.height = Int((bounds.height * cover.backingScaleFactor).rounded())
            configuration.showsCursor = false
            configuration.captureResolution = .best
            let filter = SCContentFilter(desktopIndependentWindow: wallpaper)
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration),
                  !Task.isCancelled else { continue }
            cover.show(image)
        }
    }

    #if DEBUG
    var debugWindows: [NSWindow] { windows }
    var debugHasPictures: Bool { !windows.isEmpty && windows.allSatisfy(\.hasPicture) }
    #endif
}

private final class CoverWindow: NSPanel {
    let displayID: CGDirectDisplayID
    private let screenFrame: NSRect
    private(set) var hasPicture = false

    init(screen: NSScreen) {
        displayID = screen.displayID
        screenFrame = screen.frame
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = DesktopCover.level
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isOpaque = true
        hasShadow = false
        backgroundColor = .black
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Desktop Cover"
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.contentsGravity = .resizeAspectFill
        view.layer?.masksToBounds = true
        contentView = view
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(_ image: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentView?.layer?.contents = image
        CATransaction.commit()
        hasPicture = true
    }

    func showWallpaperFile() {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == displayID }) ?? NSScreen.main,
              let url = NSWorkspace.shared.desktopImageURL(for: screen),
              let image = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        show(image)
    }
}
