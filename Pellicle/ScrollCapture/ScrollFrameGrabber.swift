import AppKit
import ScreenCaptureKit

/// Captures the scrolling area over and over. The shareable content and filter are looked up
/// once, so each frame costs a single screenshot call. Pellicle's own windows (outline, controls)
/// are always left out.
final class ScrollFrameGrabber {
    let scale: CGFloat
    /// The captured rect in global points, clipped to its display.
    let rect: CGRect
    private let filter: SCContentFilter
    private let configuration: SCStreamConfiguration

    init(rect: CGRect) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let rounded = CGRect(x: rect.minX.rounded(), y: rect.minY.rounded(), width: rect.width.rounded(), height: rect.height.rounded())
        func overlap(_ frame: CGRect) -> CGFloat {
            let intersection = frame.intersection(rounded)
            return intersection.isNull ? 0 : intersection.width * intersection.height
        }
        guard let display = content.displays.max(by: { overlap($0.frame) < overlap($1.frame) }), overlap(display.frame) > 0 else {
            throw CaptureError.noDisplay
        }
        let clipped = rounded.intersection(display.frame)
        guard clipped.width >= 1, clipped.height >= 1 else { throw CaptureError.emptyArea }

        let pid = ProcessInfo.processInfo.processIdentifier
        let filter = SCContentFilter(
            display: display, excludingApplications: content.applications.filter { $0.processID == pid }, exceptingWindows: []
        )
        let scale = SettingsStore.shared.captureScale == .oneX ? 1 : CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = clipped.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        configuration.width = Int((clipped.width * scale).rounded())
        configuration.height = Int((clipped.height * scale).rounded())
        configuration.showsCursor = false
        configuration.captureResolution = .best

        self.filter = filter
        self.configuration = configuration
        self.scale = scale
        self.rect = clipped
    }

    func grab() async throws -> CGImage {
        try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}
