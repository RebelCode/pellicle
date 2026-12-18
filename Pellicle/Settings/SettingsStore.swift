import Foundation
import Imaging
import Naming
import Observation
import Recording
import Utilities

enum CaptureScale: String, CaseIterable {
    case native
    case oneX
}

enum RecordingCodec: String, CaseIterable {
    case h264
    case hevc
}

enum CameraShape: String, CaseIterable {
    case circle
    case roundedRect
}

enum CameraSize: String, CaseIterable {
    case small
    case medium
    case large
}

enum QuickAccessCorner: String, CaseIterable {
    case bottomLeft
    case bottomRight
}

@Observable
final class SettingsStore {
    static let shared = SettingsStore(defaults: QuietMode.settingsDefaults)

    @ObservationIgnored private let defaults: UserDefaults

    var afterCaptureShowQuickAccess: Bool { didSet { defaults.set(afterCaptureShowQuickAccess, forKey: "afterCaptureShowQuickAccess") } }
    var afterCaptureCopy: Bool { didSet { defaults.set(afterCaptureCopy, forKey: "afterCaptureCopy") } }
    var afterCaptureSave: Bool { didSet { defaults.set(afterCaptureSave, forKey: "afterCaptureSave") } }
    var afterCaptureAnnotate: Bool { didSet { defaults.set(afterCaptureAnnotate, forKey: "afterCaptureAnnotate") } }

    var includeWindowShadow: Bool { didSet { defaults.set(includeWindowShadow, forKey: "includeWindowShadow") } }
    var hideDesktopIcons: Bool { didSet { defaults.set(hideDesktopIcons, forKey: "hideDesktopIcons") } }
    var captureScale: CaptureScale { didSet { defaults.set(captureScale.rawValue, forKey: "captureScale") } }
    var imageFormat: ImageFormat { didSet { defaults.set(imageFormat.rawValue, forKey: "imageFormat") } }
    var jpegQuality: Double { didSet { defaults.set(jpegQuality, forKey: "jpegQuality") } }
    var filenameTemplate: String { didSet { defaults.set(filenameTemplate, forKey: "filenameTemplate") } }
    var saveFolder: URL { didSet { defaults.set(saveFolder.path, forKey: "saveFolder") } }
    var playSound: Bool { didSet { defaults.set(playSound, forKey: "playSound") } }
    var confirmSelectionOnRelease: Bool { didSet { defaults.set(confirmSelectionOnRelease, forKey: "confirmSelectionOnRelease") } }
    /// Screenshots and text capture are cut from the frame taken when the overlay opens, so menus and hover states stay.
    var freezeScreen: Bool { didSet { defaults.set(freezeScreen, forKey: "freezeScreen") } }

    var quickAccessCorner: QuickAccessCorner { didSet { defaults.set(quickAccessCorner.rawValue, forKey: "quickAccessCorner") } }
    /// Seconds before the Quick Access Overlay closes itself; 0 means never.
    var quickAccessAutoClose: Int { didSet { defaults.set(quickAccessAutoClose, forKey: "quickAccessAutoClose") } }
    var quickAccessSize: QuickAccessSize { didSet { defaults.set(quickAccessSize.rawValue, forKey: "quickAccessSize") } }


    var hasCompletedOnboarding: Bool { didSet { defaults.set(hasCompletedOnboarding, forKey: "hasCompletedOnboarding") } }
    var showMenuBarIcon: Bool { didSet { defaults.set(showMenuBarIcon, forKey: "showMenuBarIcon") } }
    /// Lets pellicle:// links from other apps and websites capture, record and open files.
    var allowURLAutomation: Bool { didSet { defaults.set(allowURLAutomation, forKey: "allowURLAutomation") } }

    /// Global points, top-left origin of the main display.
    var lastArea: CGRect? {
        didSet {
            if let lastArea {
                defaults.set([lastArea.minX, lastArea.minY, lastArea.width, lastArea.height], forKey: "lastArea")
            } else {
                defaults.removeObject(forKey: "lastArea")
            }
        }
    }

    // Recording options
    var recordingCodec: RecordingCodec { didSet { defaults.set(recordingCodec.rawValue, forKey: "recordingCodec") } }
    var recordingFPS: Int { didSet { defaults.set(recordingFPS, forKey: "recordingFPS") } }
    var recordingShowCursor: Bool { didSet { defaults.set(recordingShowCursor, forKey: "recordingShowCursor") } }
    var recordingHighlightClicks: Bool { didSet { defaults.set(recordingHighlightClicks, forKey: "recordingHighlightClicks") } }
    var recordingSystemAudio: Bool { didSet { defaults.set(recordingSystemAudio, forKey: "recordingSystemAudio") } }
    var recordingMicrophone: Bool { didSet { defaults.set(recordingMicrophone, forKey: "recordingMicrophone") } }
    /// Unique ID of the chosen microphone; nil follows the system default.
    var recordingMicrophoneID: String? { didSet { defaults.set(recordingMicrophoneID, forKey: "recordingMicrophoneID") } }
    /// Seconds of countdown before a recording starts; 0 starts straight away.
    var recordingCountdown: Int { didSet { defaults.set(recordingCountdown, forKey: "recordingCountdown") } }
    var recordingCamera: Bool { didSet { defaults.set(recordingCamera, forKey: "recordingCamera") } }
    /// Unique ID of the chosen camera; nil uses the first one connected.
    var recordingCameraID: String? { didSet { defaults.set(recordingCameraID, forKey: "recordingCameraID") } }
    var recordingCameraShape: CameraShape { didSet { defaults.set(recordingCameraShape.rawValue, forKey: "recordingCameraShape") } }
    var recordingCameraSize: CameraSize { didSet { defaults.set(recordingCameraSize.rawValue, forKey: "recordingCameraSize") } }
    var recordingCameraMirror: Bool { didSet { defaults.set(recordingCameraMirror, forKey: "recordingCameraMirror") } }
    /// Where the bubble sits in the recorded area, as a BubblePlacement anchor; nil is the bottom-right corner.
    var recordingCameraAnchor: CGPoint? {
        didSet {
            if let recordingCameraAnchor {
                defaults.set([recordingCameraAnchor.x, recordingCameraAnchor.y], forKey: "recordingCameraAnchor")
            } else {
                defaults.removeObject(forKey: "recordingCameraAnchor")
            }
        }
    }
    var recordingKeystrokes: Bool { didSet { defaults.set(recordingKeystrokes, forKey: "recordingKeystrokes") } }
    var recordingKeystrokeMode: KeystrokeFeed.Mode { didSet { defaults.set(recordingKeystrokeMode.rawValue, forKey: "recordingKeystrokeMode") } }
    /// Leaves notification banners out of recordings.
    var recordingHideNotifications: Bool { didSet { defaults.set(recordingHideNotifications, forKey: "recordingHideNotifications") } }
    var gifFPS: Int { didSet { defaults.set(gifFPS, forKey: "gifFPS") } }
    var gifMaxWidth: Int { didSet { defaults.set(gifMaxWidth, forKey: "gifMaxWidth") } }

    // Video editor export
    var videoExportFormat: String { didSet { defaults.set(videoExportFormat, forKey: "videoExportFormat") } }
    var videoExportCodec: RecordingCodec { didSet { defaults.set(videoExportCodec.rawValue, forKey: "videoExportCodec") } }
    var videoExportQuality: String { didSet { defaults.set(videoExportQuality, forKey: "videoExportQuality") } }
    /// Shorter side in pixels of an exported video; 0 keeps the recording's size.
    var videoExportShortSide: Int { didSet { defaults.set(videoExportShortSide, forKey: "videoExportShortSide") } }

    // History
    /// Number of captures kept; 0 turns history off.
    var historyLimit: Int { didSet { defaults.set(historyLimit, forKey: "historyLimit") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }

        afterCaptureShowQuickAccess = bool("afterCaptureShowQuickAccess", true)
        afterCaptureCopy = bool("afterCaptureCopy", true)
        afterCaptureSave = bool("afterCaptureSave", false)
        afterCaptureAnnotate = bool("afterCaptureAnnotate", false)
        includeWindowShadow = bool("includeWindowShadow", true)
        hideDesktopIcons = bool("hideDesktopIcons", false)
        captureScale = defaults.string(forKey: "captureScale").flatMap(CaptureScale.init) ?? .native
        imageFormat = defaults.string(forKey: "imageFormat").flatMap { ImageFormat(rawValue: $0) } ?? .png
        jpegQuality = defaults.object(forKey: "jpegQuality") as? Double ?? 0.9
        filenameTemplate = defaults.string(forKey: "filenameTemplate") ?? FilenameTemplate.defaultPattern
        saveFolder = defaults.string(forKey: "saveFolder").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? URL.desktopDirectory
        playSound = bool("playSound", true)
        confirmSelectionOnRelease = bool("confirmSelectionOnRelease", true)
        freezeScreen = bool("freezeScreen", true)
        quickAccessCorner = defaults.string(forKey: "quickAccessCorner").flatMap(QuickAccessCorner.init) ?? .bottomLeft
        quickAccessAutoClose = defaults.object(forKey: "quickAccessAutoClose") as? Int ?? 0
        hasCompletedOnboarding = bool("hasCompletedOnboarding", false)
        quickAccessSize = defaults.string(forKey: "quickAccessSize").flatMap(QuickAccessSize.init) ?? .medium
        showMenuBarIcon = bool("showMenuBarIcon", true)
        allowURLAutomation = bool("allowURLAutomation", false)
        recordingCodec = defaults.string(forKey: "recordingCodec").flatMap(RecordingCodec.init) ?? .h264
        recordingFPS = defaults.object(forKey: "recordingFPS") as? Int ?? 30
        recordingShowCursor = bool("recordingShowCursor", true)
        recordingHighlightClicks = bool("recordingHighlightClicks", false)
        recordingSystemAudio = bool("recordingSystemAudio", false)
        recordingMicrophone = bool("recordingMicrophone", false)
        recordingMicrophoneID = defaults.string(forKey: "recordingMicrophoneID")
        recordingCountdown = defaults.object(forKey: "recordingCountdown") as? Int ?? 3
        recordingCamera = bool("recordingCamera", false)
        recordingCameraID = defaults.string(forKey: "recordingCameraID")
        recordingCameraShape = defaults.string(forKey: "recordingCameraShape").flatMap(CameraShape.init) ?? .circle
        recordingCameraSize = defaults.string(forKey: "recordingCameraSize").flatMap(CameraSize.init) ?? .medium
        recordingCameraMirror = bool("recordingCameraMirror", true)
        if let values = defaults.array(forKey: "recordingCameraAnchor") as? [Double], values.count == 2 {
            recordingCameraAnchor = CGPoint(x: values[0], y: values[1])
        } else {
            recordingCameraAnchor = nil
        }
        recordingKeystrokes = bool("recordingKeystrokes", false)
        recordingKeystrokeMode = defaults.string(forKey: "recordingKeystrokeMode").flatMap(KeystrokeFeed.Mode.init) ?? .shortcuts
        recordingHideNotifications = bool("recordingHideNotifications", true)
        gifFPS = defaults.object(forKey: "gifFPS") as? Int ?? 15
        gifMaxWidth = defaults.object(forKey: "gifMaxWidth") as? Int ?? 800
        videoExportFormat = defaults.string(forKey: "videoExportFormat") ?? "mp4"
        videoExportCodec = defaults.string(forKey: "videoExportCodec").flatMap(RecordingCodec.init) ?? .h264
        videoExportQuality = defaults.string(forKey: "videoExportQuality") ?? "high"
        videoExportShortSide = defaults.object(forKey: "videoExportShortSide") as? Int ?? 0
        historyLimit = defaults.object(forKey: "historyLimit") as? Int ?? 100
        if let values = defaults.array(forKey: "lastArea") as? [Double], values.count == 4 {
            lastArea = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
        } else {
            lastArea = nil
        }
    }
}
