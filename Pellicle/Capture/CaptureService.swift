import AppKit
import ScreenCaptureKit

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
    /// The rect is clipped to the display that holds most of it. cursor puts the pointer in the shot.
    func captureRect(_ rect: CGRect, cursor: Bool? = nil) async throws -> Capture {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let rounded = CGRect(x: rect.minX.rounded(), y: rect.minY.rounded(), width: rect.width.rounded(), height: rect.height.rounded())
        guard let display = content.displays.max(by: { overlap($0.frame, rounded) < overlap($1.frame, rounded) }),
              overlap(display.frame, rounded) > 0 else { throw CaptureError.noDisplay }
        let clipped = rounded.intersection(display.frame)
        guard clipped.width >= 1, clipped.height >= 1 else { throw CaptureError.emptyArea }

        let filter = displayFilter(display, content: content)
        let scale = outputScale(for: filter)
        let local = clipped.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        let image = try await captureImage(filter: filter, sourceRect: local, size: clipped.size, scale: scale, cursor: cursor ?? false)
        return Capture(kind: .image(image, scale: scale), sourceRect: clipped)
    }

    func captureDisplay(_ screen: NSScreen, cursor: Bool? = nil) async throws -> Capture {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else { throw CaptureError.noDisplay }
        let filter = displayFilter(display, content: content)
        let scale = outputScale(for: filter)
        let bounds = CGRect(origin: .zero, size: display.frame.size)
        let image = try await captureImage(filter: filter, sourceRect: bounds, size: bounds.size, scale: scale, cursor: cursor ?? false)
        return Capture(kind: .image(image, scale: scale), sourceRect: display.frame)
    }

    func captureWindow(_ windowID: CGWindowID) async throws -> Capture {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else { throw CaptureError.windowNotFound }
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

    /// Native-resolution images of each display, for the selection loupe and for freezing the screen.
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

    /// Cuts `rect` (global points) out of a display image from `snapshots(of:)`, at the scale a live capture would use.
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

    private func captureImage(filter: SCContentFilter, sourceRect: CGRect, size: CGSize, scale: CGFloat, cursor: Bool = false) async throws -> CGImage {
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = sourceRect
        configuration.width = Int((size.width * scale).rounded())
        configuration.height = Int((size.height * scale).rounded())
        configuration.showsCursor = cursor
        configuration.captureResolution = .best
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    /// Always leaves out Pellicle's own windows; optionally leaves out the Finder desktop icons
    /// by excluding Finder and adding back its normal windows. `windowIDs` are Pellicle windows that stay in the capture.
    /// Passing the notification process leaves its banners out while keeping its desktop widgets.
    func displayFilter(_ display: SCDisplay, content: SCShareableContent, keeping windowIDs: Set<CGWindowID> = [],
                       hidingNotifications notifications: SCRunningApplication? = nil) -> SCContentFilter {
        let pid = ProcessInfo.processInfo.processIdentifier
        var excludedApps = content.applications.filter { $0.processID == pid }
        let kept = windowIDs.union(DesktopCover.shared.windowIDs)
        var exceptedWindows = content.windows.filter { kept.contains($0.windowID) }
        if settings.hideDesktopIcons, let finder = content.applications.first(where: { $0.bundleIdentifier == "com.apple.finder" }) {
            excludedApps.append(finder)
            exceptedWindows += content.windows.filter { $0.owningApplication?.processID == finder.processID && $0.windowLayer >= 0 }
        }
        if let notifications {
            excludedApps.append(notifications)
            if !settings.hideDesktopIcons {
                exceptedWindows += content.windows.filter { $0.owningApplication?.processID == notifications.processID && $0.windowLayer < 0 }
            }
        }
        return SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: exceptedWindows)
    }

    private func outputScale(for filter: SCContentFilter) -> CGFloat {
        settings.captureScale == .oneX ? 1 : CGFloat(filter.pointPixelScale)
    }

    private func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        return intersection.isNull ? 0 : intersection.width * intersection.height
    }
}
