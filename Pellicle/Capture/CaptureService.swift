import AppKit
import Imaging
import ScreenCaptureKit
import Utilities

enum CaptureError: LocalizedError {
    case noDisplay
    case windowNotFound
    case emptyArea

    var errorDescription: String? {
        switch self {
        case .noDisplay: "No display found for that area."
        case .windowNotFound: "That window is no longer on screen."
        case .emptyArea: "The selected area is empty."
        }
    }
}

final class CaptureService {
    static let shared = CaptureService()

    private let settings = SettingsStore.shared

    /// Captures a rect given in global points (top-left origin of the main display).
    /// The rect is clipped to the display that holds most of it.
    func captureRect(_ rect: CGRect) async throws -> Capture {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let rounded = CGRect(x: rect.minX.rounded(), y: rect.minY.rounded(), width: rect.width.rounded(), height: rect.height.rounded())
        guard let display = content.displays.max(by: { overlap($0.frame, rounded) < overlap($1.frame, rounded) }),
              overlap(display.frame, rounded) > 0 else { throw CaptureError.noDisplay }
        let clipped = rounded.intersection(display.frame)
        guard clipped.width >= 1, clipped.height >= 1 else { throw CaptureError.emptyArea }

        let filter = displayFilter(display, content: content)
        let scale = outputScale(for: filter)
        let local = clipped.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        let image = try await captureImage(filter: filter, sourceRect: local, size: clipped.size, scale: scale)
        return Capture(kind: .image(image, scale: scale), sourceRect: clipped)
    }

    func captureDisplay(_ screen: NSScreen) async throws -> Capture {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else { throw CaptureError.noDisplay }
        let filter = displayFilter(display, content: content)
        let scale = outputScale(for: filter)
        let bounds = CGRect(origin: .zero, size: display.frame.size)
        let image = try await captureImage(filter: filter, sourceRect: bounds, size: bounds.size, scale: scale)
        return Capture(kind: .image(image, scale: scale), sourceRect: display.frame)
    }

    /// A capture of a whole display without the black band a full-screen app leaves beside the notch.
    /// With the menu bar on show the band isn't black, so the capture keeps it.
    func croppingNotch(_ capture: Capture, on screen: NSScreen) -> Capture {
        let inset = screen.safeAreaInsets.top
        guard settings.cropNotch, inset > 0, case .image(let image, let scale) = capture.kind,
              let cropped = NotchCrop.cropped(image, bandRows: Int((inset * scale).rounded())) else { return capture }
        var result = capture
        result.kind = .image(cropped, scale: scale)
        result.sourceRect = capture.sourceRect.map { CGRect(x: $0.minX, y: $0.minY + inset, width: $0.width, height: $0.height - inset) }
        return result
    }

    func captureWindow(_ windowID: CGWindowID) async throws -> Capture {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else { throw CaptureError.windowNotFound }
        return try await captureWindow(window)
    }

    /// Each window on its own, as a click on it would take it, from one look at the screen. Windows already gone are left out.
    func captureWindows(_ windowIDs: [CGWindowID]) async -> [CGWindowID: Capture] {
        guard !windowIDs.isEmpty, let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return [:] }
        var captures: [CGWindowID: Capture] = [:]
        for id in windowIDs {
            guard let window = content.windows.first(where: { $0.windowID == id }) else { continue }
            captures[id] = try? await captureWindow(window)
        }
        return captures
    }

    private func captureWindow(_ window: SCWindow) async throws -> Capture {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = outputScale(for: filter)
        let configuration = SCStreamConfiguration()
        configuration.ignoreShadowsSingleWindow = !settings.includeWindowShadow
        configuration.shouldBeOpaque = false
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.width = Int((filter.contentRect.width * scale).rounded())
        configuration.height = Int((filter.contentRect.height * scale).rounded())
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        var capture = Capture(kind: .image(image, scale: scale), sourceRect: window.frame)
        capture.isWindow = true
        return capture
    }

    /// Native-resolution images of each display, for the selection loupe.
    func snapshots(of screens: [NSScreen]) async -> [CGDirectDisplayID: CGImage] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return [:] }
        var images: [CGDirectDisplayID: CGImage] = [:]
        for screen in screens {
            guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else { continue }
            let filter = displayFilter(display, content: content)
            let bounds = CGRect(origin: .zero, size: display.frame.size)
            images[screen.displayID] = try? await captureImage(filter: filter, sourceRect: bounds, size: bounds.size, scale: CGFloat(filter.pointPixelScale))
        }
        return images
    }

    /// The screen to freeze, each display taken twice from one look at the screen: as a capture takes it, to cut
    /// captures from, and exactly as it looks, Pellicle's own windows included, to show while it's frozen.
    func frozenImages(of screens: [NSScreen]) async -> (captures: [CGDirectDisplayID: CGImage], shown: [CGDirectDisplayID: CGImage]) {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return ([:], [:]) }
        var captures: [CGDirectDisplayID: CGImage] = [:], shown: [CGDirectDisplayID: CGImage] = [:]
        for screen in screens {
            guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else { continue }
            let filter = displayFilter(display, content: content)
            let bounds = CGRect(origin: .zero, size: display.frame.size)
            let scale = CGFloat(filter.pointPixelScale)
            shown[screen.displayID] = try? await captureImage(filter: SCContentFilter(display: display, excludingWindows: []), sourceRect: bounds, size: bounds.size, scale: scale)
            captures[screen.displayID] = try? await captureImage(filter: filter, sourceRect: bounds, size: bounds.size, scale: scale)
        }
        return (captures, shown)
    }

    /// Cuts `rect` (global points) out of a display image from `snapshots(of:)` or `frozenImages(of:)`, at the scale a live capture would use.
    func capture(_ rect: CGRect, from snapshot: CGImage, of screen: NSScreen) -> Capture? {
        let display = Displays.globalRect(fromAppKit: screen.frame)
        let pixelScale = CGFloat(snapshot.width) / display.width
        let local = rect.offsetBy(dx: -display.minX, dy: -display.minY)
        let pixels = CGRect(
            x: (local.minX * pixelScale).rounded(), y: (local.minY * pixelScale).rounded(),
            width: (local.width * pixelScale).rounded(), height: (local.height * pixelScale).rounded()
        )
        guard pixels.width >= 1, pixels.height >= 1, let cropped = snapshot.cropping(to: pixels) else { return nil }
        guard settings.captureScale == .oneX, pixelScale > 1 else {
            return Capture(kind: .image(cropped, scale: pixelScale), sourceRect: rect)
        }
        let image = cropped.thumbnail(maxPixelSize: Int(max(local.width, local.height).rounded()))
        return Capture(kind: .image(image, scale: 1), sourceRect: rect)
    }

    private func captureImage(filter: SCContentFilter, sourceRect: CGRect, size: CGSize, scale: CGFloat) async throws -> CGImage {
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = sourceRect
        configuration.width = Int((size.width * scale).rounded())
        configuration.height = Int((size.height * scale).rounded())
        configuration.showsCursor = false
        configuration.captureResolution = .best
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    /// Always leaves out Pellicle's own windows. Hiding the desktop leaves out Finder's icons and the desktop widgets,
    /// keeping Finder windows and notification banners. `windowIDs` are Pellicle windows that stay in the capture.
    /// Passing the notification process leaves its banners out as well.
    func displayFilter(_ display: SCDisplay, content: SCShareableContent, keeping windowIDs: Set<CGWindowID> = [],
                       hidingNotifications notifications: SCRunningApplication? = nil) -> SCContentFilter {
        let pid = ProcessInfo.processInfo.processIdentifier
        let exclusion = desktopExclusion(content, hidingNotifications: notifications)
        let kept = windowIDs.union(DesktopCover.shared.windowIDs).union(exclusion.keptWindows)
        let excludedApps = content.applications.filter { $0.processID == pid || exclusion.apps.contains($0.processID) }
        let exceptedWindows = content.windows.filter { kept.contains($0.windowID) }
        return SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: exceptedWindows)
    }

    /// The apps and windows the desktop settings leave out of a capture of `content`.
    func desktopExclusion(_ content: SCShareableContent, hidingNotifications notifications: SCRunningApplication? = nil) -> CapturableWindows.Exclusion {
        let finder = content.applications.first { $0.bundleIdentifier == "com.apple.finder" }
        let center = notifications ?? content.applications.first { $0.bundleIdentifier == "com.apple.notificationcenterui" }
        return CapturableWindows.exclusion(
            windows: content.windows.compactMap { window in
                window.owningApplication.map { CapturableWindows.Window(id: window.windowID, owner: $0.processID, layer: window.windowLayer) }
            },
            finder: finder?.processID, notificationCenter: center?.processID,
            hideDesktop: settings.hideDesktopIcons, hideNotifications: notifications != nil
        )
    }

    private func outputScale(for filter: SCContentFilter) -> CGFloat {
        settings.captureScale == .oneX ? 1 : CGFloat(filter.pointPixelScale)
    }

    private func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        return intersection.isNull ? 0 : intersection.width * intersection.height
    }
}
