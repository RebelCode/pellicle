import Annotation
import Foundation
import Imaging
import MotionTrack
import Naming
import Observation
import Recording
import Upload
import Utilities

enum CaptureScale: String, CaseIterable {
    case native
    case oneX
}

enum RecordingCodec: String, CaseIterable {
    case h264
    case hevc
}

enum BeautifyAutoApply: String, CaseIterable {
    case never
    case windows
    case all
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

@Observable
final class SettingsStore {
    static let shared = SettingsStore(defaults: QuietMode.settingsDefaults)

    @ObservationIgnored private let defaults: UserDefaults

    var afterCaptureShowQuickAccess: Bool { didSet { defaults.set(afterCaptureShowQuickAccess, forKey: "afterCaptureShowQuickAccess") } }
    var afterCaptureCopy: Bool { didSet { defaults.set(afterCaptureCopy, forKey: "afterCaptureCopy") } }
    var afterCaptureSave: Bool { didSet { defaults.set(afterCaptureSave, forKey: "afterCaptureSave") } }
    var afterCaptureAnnotate: Bool { didSet { defaults.set(afterCaptureAnnotate, forKey: "afterCaptureAnnotate") } }
    var afterCapturePin: Bool { didSet { defaults.set(afterCapturePin, forKey: "afterCapturePin") } }
    var afterRecordingShowQuickAccess: Bool { didSet { defaults.set(afterRecordingShowQuickAccess, forKey: "afterRecordingShowQuickAccess") } }
    var afterRecordingCopy: Bool { didSet { defaults.set(afterRecordingCopy, forKey: "afterRecordingCopy") } }
    var afterRecordingSave: Bool { didSet { defaults.set(afterRecordingSave, forKey: "afterRecordingSave") } }
    var afterCaptureUpload: Bool { didSet { defaults.set(afterCaptureUpload, forKey: "afterCaptureUpload") } }
    var afterRecordingUpload: Bool { didSet { defaults.set(afterRecordingUpload, forKey: "afterRecordingUpload") } }

    // Upload, to the person's own S3-compatible storage. The secret key is kept in the Keychain, never here.
    var uploadEndpoint: String { didSet { defaults.set(uploadEndpoint, forKey: "uploadEndpoint") } }
    var uploadRegion: String { didSet { defaults.set(uploadRegion, forKey: "uploadRegion") } }
    var uploadBucket: String { didSet { defaults.set(uploadBucket, forKey: "uploadBucket") } }
    var uploadAccessKeyID: String { didSet { defaults.set(uploadAccessKeyID, forKey: "uploadAccessKeyID") } }
    var uploadPrefix: String { didSet { defaults.set(uploadPrefix, forKey: "uploadPrefix") } }
    /// Where uploads open without credentials; empty makes presigned links instead.
    var uploadPublicURL: String { didSet { defaults.set(uploadPublicURL, forKey: "uploadPublicURL") } }
    var uploadAddressing: UploadDestination.Addressing { didSet { defaults.set(uploadAddressing.rawValue, forKey: "uploadAddressing") } }
    /// Seconds a presigned link works.
    var uploadLinkLifetime: Int { didSet { defaults.set(uploadLinkLifetime, forKey: "uploadLinkLifetime") } }
    /// Gives uploads random names that can't be guessed; off keeps the capture's file name.
    var uploadRandomNames: Bool { didSet { defaults.set(uploadRandomNames, forKey: "uploadRandomNames") } }

    var includeWindowShadow: Bool { didSet { defaults.set(includeWindowShadow, forKey: "includeWindowShadow") } }
    var hideDesktopIcons: Bool { didSet { defaults.set(hideDesktopIcons, forKey: "hideDesktopIcons") } }
    /// Draws the pointer into screenshots where it was when the capture started.
    var captureCursor: Bool { didSet { defaults.set(captureCursor, forKey: "captureCursor") } }
    /// Edges of a dragged area pull onto the window edges near them.
    var snapToWindowEdges: Bool { didSet { defaults.set(snapToWindowEdges, forKey: "snapToWindowEdges") } }
    /// Full-screen captures on a display with a notch leave out the black band a full-screen app has beside it.
    var cropNotch: Bool { didSet { defaults.set(cropNotch, forKey: "cropNotch") } }
    var captureScale: CaptureScale { didSet { defaults.set(captureScale.rawValue, forKey: "captureScale") } }
    var imageFormat: ImageFormat { didSet { defaults.set(imageFormat.rawValue, forKey: "imageFormat") } }
    /// Quality for JPEG, WebP and HEIC, 0 to 1; kept under its original key from when only JPEG had one.
    var imageQuality: Double { didSet { defaults.set(imageQuality, forKey: "jpegQuality") } }
    /// Asks for a file name before a capture is saved to the folder.
    var askForName: Bool { didSet { defaults.set(askForName, forKey: "askForName") } }
    var selfTimerSeconds: Int { didSet { defaults.set(selfTimerSeconds, forKey: "selfTimerSeconds") } }
    /// The mode All-In-One opens in: the last one used.
    var allInOneMode: CaptureMode { didSet { defaults.set(allInOneMode.rawValue, forKey: "allInOneMode") } }
    /// Delay All-In-One applies to stills; 0 is off.
    var allInOneTimer: Int { didSet { defaults.set(allInOneTimer, forKey: "allInOneTimer") } }
    var filenameTemplate: String { didSet { defaults.set(filenameTemplate, forKey: "filenameTemplate") } }
    /// Fills the template's date and time in UTC instead of this Mac's time zone.
    var filenameUsesUTC: Bool { didSet { defaults.set(filenameUsesUTC, forKey: "filenameUsesUTC") } }
    /// The number the template's {#} gives the next file saved to the folder.
    var filenameCounter: Int { didSet { defaults.set(filenameCounter, forKey: "filenameCounter") } }
    /// Redraws screenshots in sRGB as they're taken, so they look the same everywhere.
    var convertToSRGB: Bool { didSet { defaults.set(convertToSRGB, forKey: "convertToSRGB") } }
    /// Warnings someone ticked Don’t ask again on, by Warning raw value.
    var suppressedWarnings: [String] { didSet { defaults.set(suppressedWarnings, forKey: "suppressedWarnings") } }
    var saveFolder: URL { didSet { defaults.set(saveFolder.path, forKey: "saveFolder") } }
    var playSound: Bool { didSet { defaults.set(playSound, forKey: "playSound") } }
    var confirmSelectionOnRelease: Bool { didSet { defaults.set(confirmSelectionOnRelease, forKey: "confirmSelectionOnRelease") } }
    /// Screenshots and text capture are cut from the frame taken when the overlay opens, so menus and hover states stay.
    var freezeScreen: Bool { didSet { defaults.set(freezeScreen, forKey: "freezeScreen") } }
    /// Links in captured text paste as links, and a capture that's only a link offers to open it.
    var textCaptureDetectsLinks: Bool { didSet { defaults.set(textCaptureDetectsLinks, forKey: "textCaptureDetectsLinks") } }

    var quickAccessCorner: QuickAccessCorner { didSet { defaults.set(quickAccessCorner.rawValue, forKey: "quickAccessCorner") } }
    /// Seconds before the Quick Access Overlay closes itself; 0 means never.
    var quickAccessAutoClose: Int { didSet { defaults.set(quickAccessAutoClose, forKey: "quickAccessAutoClose") } }
    var quickAccessSize: QuickAccessSize { didSet { defaults.set(quickAccessSize.rawValue, forKey: "quickAccessSize") } }
    /// The display the thumbnails open on.
    var quickAccessDisplay: QuickAccessDisplay { didSet { defaults.set(quickAccessDisplay.rawValue, forKey: "quickAccessDisplay") } }
    /// Draws the thin edge around pinned screenshots that keeps them apart from what's behind.
    var pinShowsBorder: Bool { didSet { defaults.set(pinShowsBorder, forKey: "pinShowsBorder") } }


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
    var recordingResolution: RecordingResolution { didSet { defaults.set(recordingResolution.rawValue, forKey: "recordingResolution") } }
    /// Mixes the microphone and system audio down to one channel each, so a mic on one input plays in both ears.
    var recordingMonoAudio: Bool { didSet { defaults.set(recordingMonoAudio, forKey: "recordingMonoAudio") } }
    /// Points out a microphone that hears nothing a few seconds into a recording.
    var recordingSilenceWarning: Bool { didSet { defaults.set(recordingSilenceWarning, forKey: "recordingSilenceWarning") } }
    /// Dims the screen around the area while a recording is paused.
    var recordingDimWhilePaused: Bool { didSet { defaults.set(recordingDimWhilePaused, forKey: "recordingDimWhilePaused") } }
    var recordingShowCursor: Bool { didSet { defaults.set(recordingShowCursor, forKey: "recordingShowCursor") } }
    var recordingHighlightClicks: Bool { didSet { defaults.set(recordingHighlightClicks, forKey: "recordingHighlightClicks") } }
    var recordingClickStyle: ClickHighlightStyle {
        didSet { defaults.set(try? JSONEncoder().encode(recordingClickStyle), forKey: "recordingClickStyle") }
    }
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
    var recordingKeystrokePosition: KeystrokePosition { didSet { defaults.set(recordingKeystrokePosition.rawValue, forKey: "recordingKeystrokePosition") } }
    var recordingKeystrokeSize: KeystrokeSize { didSet { defaults.set(recordingKeystrokeSize.rawValue, forKey: "recordingKeystrokeSize") } }
    var recordingKeystrokeStyle: KeystrokeStyle { didSet { defaults.set(recordingKeystrokeStyle.rawValue, forKey: "recordingKeystrokeStyle") } }
    /// Leaves notification banners out of recordings.
    var recordingHideNotifications: Bool { didSet { defaults.set(recordingHideNotifications, forKey: "recordingHideNotifications") } }
    var gifFPS: Int { didSet { defaults.set(gifFPS, forKey: "gifFPS") } }
    var gifMaxWidth: Int { didSet { defaults.set(gifMaxWidth, forKey: "gifMaxWidth") } }

    /// Annotation colours picked outside the palette, newest first.
    var recentAnnotationColors: [RGBAColor] {
        didSet { defaults.set(try? JSONEncoder().encode(recentAnnotationColors), forKey: "recentAnnotationColors") }
    }
    /// Colours saved in the colour popover, in the order they were saved.
    var savedAnnotationColors: [RGBAColor] {
        didSet { defaults.set(try? JSONEncoder().encode(savedAnnotationColors), forKey: "savedAnnotationColors") }
    }

    // Video editor export
    var videoExportFormat: String { didSet { defaults.set(videoExportFormat, forKey: "videoExportFormat") } }
    var videoExportCodec: RecordingCodec { didSet { defaults.set(videoExportCodec.rawValue, forKey: "videoExportCodec") } }
    var videoExportQuality: String { didSet { defaults.set(videoExportQuality, forKey: "videoExportQuality") } }
    /// Shorter side in pixels of an exported video; 0 keeps the recording's size.
    var videoExportShortSide: Int { didSet { defaults.set(videoExportShortSide, forKey: "videoExportShortSide") } }
    /// How recordings draw the cursor, both when they finish and in the editor.
    var videoCursorSmoothing: Bool { didSet { defaults.set(videoCursorSmoothing, forKey: "videoCursorSmoothing") } }
    var videoCursorSize: Double { didSet { defaults.set(videoCursorSize, forKey: "videoCursorSize") } }
    var videoClickRipple: Bool { didSet { defaults.set(videoClickRipple, forKey: "videoClickRipple") } }
    var videoCursorShape: CursorStyle.Shape { didSet { defaults.set(videoCursorShape.rawValue, forKey: "videoCursorShape") } }
    /// The ripple and highlight colour; nil follows the accent colour.
    var videoCursorColor: CursorColor? {
        didSet {
            if let data = videoCursorColor.flatMap({ try? JSONEncoder().encode($0) }) {
                defaults.set(data, forKey: "videoCursorColor")
            } else {
                defaults.removeObject(forKey: "videoCursorColor")
            }
        }
    }
    var videoCursorHidesIdle: Bool { didSet { defaults.set(videoCursorHidesIdle, forKey: "videoCursorHidesIdle") } }
    /// Blur on fast zooms and cursor moves in the editor and its exports.
    var videoMotionBlur: Bool { didSet { defaults.set(videoMotionBlur, forKey: "videoMotionBlur") } }
    var videoMotionBlurStrength: Double { didSet { defaults.set(videoMotionBlurStrength, forKey: "videoMotionBlurStrength") } }
    /// The editor zooms in on clicks when it opens a recording that logged them.
    var videoAutoZoom: Bool { didSet { defaults.set(videoAutoZoom, forKey: "videoAutoZoom") } }
    var videoZoomDepth: Double { didSet { defaults.set(videoZoomDepth, forKey: "videoZoomDepth") } }
    /// The last look given to a recording's background. Whether it's on is chosen per recording, so enabled is never kept.
    var videoBackdrop: BeautifyStyle {
        didSet {
            var kept = videoBackdrop
            kept.enabled = false
            if let data = try? JSONEncoder().encode(kept) { defaults.set(data, forKey: "videoBackdrop") }
        }
    }

    // Beautify
    var beautifyPresets: BeautifyPresetLibrary {
        didSet { if let data = try? JSONEncoder().encode(beautifyPresets) { defaults.set(data, forKey: "beautifyPresets") } }
    }
    /// Which fresh captures the default preset styles.
    var beautifyAutoApply: BeautifyAutoApply { didSet { defaults.set(beautifyAutoApply.rawValue, forKey: "beautifyAutoApply") } }
    /// Renders the default preset into copies, saves and the thumbnail too, not only the editor.
    var beautifyAutoApplyOutside: Bool { didSet { defaults.set(beautifyAutoApplyOutside, forKey: "beautifyAutoApplyOutside") } }

    // History
    /// Number of captures kept; 0 turns history off.
    var historyLimit: Int { didSet { defaults.set(historyLimit, forKey: "historyLimit") } }
    /// How long History keeps a capture.
    var historyRetention: HistoryRetention { didSet { defaults.set(historyRetention.rawValue, forKey: "historyRetentionDays") } }
    /// Reads the text in screenshots so History search finds them by their words.
    var historyTextSearch: Bool { didSet { defaults.set(historyTextSearch, forKey: "historyTextSearch") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }

        let showQuickAccess = bool("afterCaptureShowQuickAccess", true)
        let copy = bool("afterCaptureCopy", true)
        let save = bool("afterCaptureSave", false)
        afterCaptureShowQuickAccess = showQuickAccess
        afterCaptureCopy = copy
        afterCaptureSave = save
        afterCaptureAnnotate = bool("afterCaptureAnnotate", false)
        afterCapturePin = bool("afterCapturePin", false)
        // Recordings followed the screenshot toggles before they had their own; they start from those, kept apart from then on.
        for (key, value) in [("afterRecordingShowQuickAccess", showQuickAccess), ("afterRecordingCopy", copy), ("afterRecordingSave", save)]
        where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
        afterRecordingShowQuickAccess = bool("afterRecordingShowQuickAccess", showQuickAccess)
        afterRecordingCopy = bool("afterRecordingCopy", copy)
        afterRecordingSave = bool("afterRecordingSave", save)
        afterCaptureUpload = bool("afterCaptureUpload", false)
        afterRecordingUpload = bool("afterRecordingUpload", false)
        uploadEndpoint = defaults.string(forKey: "uploadEndpoint") ?? ""
        uploadRegion = defaults.string(forKey: "uploadRegion") ?? ""
        uploadBucket = defaults.string(forKey: "uploadBucket") ?? ""
        uploadAccessKeyID = defaults.string(forKey: "uploadAccessKeyID") ?? ""
        uploadPrefix = defaults.string(forKey: "uploadPrefix") ?? ""
        uploadPublicURL = defaults.string(forKey: "uploadPublicURL") ?? ""
        uploadAddressing = defaults.string(forKey: "uploadAddressing").flatMap(UploadDestination.Addressing.init) ?? .path
        uploadLinkLifetime = defaults.object(forKey: "uploadLinkLifetime") as? Int ?? UploadDestination.defaultLinkLifetime
        uploadRandomNames = bool("uploadRandomNames", true)
        includeWindowShadow = bool("includeWindowShadow", true)
        hideDesktopIcons = bool("hideDesktopIcons", false)
        captureCursor = bool("captureCursor", false)
        snapToWindowEdges = bool("snapToWindowEdges", true)
        cropNotch = bool("cropNotch", true)
        captureScale = defaults.string(forKey: "captureScale").flatMap(CaptureScale.init) ?? .native
        imageFormat = defaults.string(forKey: "imageFormat").flatMap { ImageFormat(rawValue: $0) } ?? .png
        imageQuality = defaults.object(forKey: "jpegQuality") as? Double ?? 0.9
        askForName = bool("askForName", false)
        selfTimerSeconds = SelfTimer.clamped(defaults.object(forKey: "selfTimerSeconds") as? Int ?? SelfTimer.defaultSeconds)
        allInOneMode = defaults.string(forKey: "allInOneMode").flatMap(CaptureMode.init) ?? .area
        allInOneTimer = defaults.object(forKey: "allInOneTimer") as? Int ?? 0
        filenameTemplate = defaults.string(forKey: "filenameTemplate") ?? FilenameTemplate.defaultPattern
        filenameUsesUTC = bool("filenameUsesUTC", false)
        filenameCounter = defaults.object(forKey: "filenameCounter") as? Int ?? 1
        convertToSRGB = bool("convertToSRGB", false)
        suppressedWarnings = defaults.stringArray(forKey: "suppressedWarnings") ?? []
        saveFolder = defaults.string(forKey: "saveFolder").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? URL.desktopDirectory
        playSound = bool("playSound", true)
        confirmSelectionOnRelease = bool("confirmSelectionOnRelease", true)
        freezeScreen = bool("freezeScreen", true)
        textCaptureDetectsLinks = bool("textCaptureDetectsLinks", true)
        quickAccessCorner = defaults.string(forKey: "quickAccessCorner").flatMap(QuickAccessCorner.init) ?? .bottomLeft
        quickAccessAutoClose = defaults.object(forKey: "quickAccessAutoClose") as? Int ?? 0
        hasCompletedOnboarding = bool("hasCompletedOnboarding", false)
        quickAccessSize = defaults.string(forKey: "quickAccessSize").flatMap(QuickAccessSize.init) ?? .medium
        quickAccessDisplay = defaults.string(forKey: "quickAccessDisplay").flatMap(QuickAccessDisplay.init(rawValue:)) ?? .pointer
        pinShowsBorder = bool("pinShowsBorder", true)
        showMenuBarIcon = bool("showMenuBarIcon", true)
        allowURLAutomation = bool("allowURLAutomation", false)
        recordingCodec = defaults.string(forKey: "recordingCodec").flatMap(RecordingCodec.init) ?? .h264
        recordingFPS = defaults.object(forKey: "recordingFPS") as? Int ?? 30
        recordingResolution = defaults.string(forKey: "recordingResolution").flatMap(RecordingResolution.init) ?? .native
        recordingMonoAudio = bool("recordingMonoAudio", false)
        recordingSilenceWarning = bool("recordingSilenceWarning", true)
        recordingDimWhilePaused = bool("recordingDimWhilePaused", true)
        recordingShowCursor = bool("recordingShowCursor", true)
        recordingHighlightClicks = bool("recordingHighlightClicks", false)
        recordingClickStyle = defaults.data(forKey: "recordingClickStyle").flatMap { try? JSONDecoder().decode(ClickHighlightStyle.self, from: $0) } ?? .standard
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
        recordingKeystrokePosition = defaults.string(forKey: "recordingKeystrokePosition").flatMap(KeystrokePosition.init) ?? .bottom
        recordingKeystrokeSize = defaults.string(forKey: "recordingKeystrokeSize").flatMap(KeystrokeSize.init) ?? .medium
        recordingKeystrokeStyle = defaults.string(forKey: "recordingKeystrokeStyle").flatMap(KeystrokeStyle.init) ?? .dark
        recordingHideNotifications = bool("recordingHideNotifications", true)
        gifFPS = defaults.object(forKey: "gifFPS") as? Int ?? 15
        gifMaxWidth = defaults.object(forKey: "gifMaxWidth") as? Int ?? 800
        videoExportFormat = defaults.string(forKey: "videoExportFormat") ?? "mp4"
        videoExportCodec = defaults.string(forKey: "videoExportCodec").flatMap(RecordingCodec.init) ?? .h264
        videoExportQuality = defaults.string(forKey: "videoExportQuality") ?? "high"
        videoExportShortSide = defaults.object(forKey: "videoExportShortSide") as? Int ?? 0
        videoCursorSmoothing = bool("videoCursorSmoothing", true)
        videoCursorSize = defaults.object(forKey: "videoCursorSize") as? Double ?? 1
        videoClickRipple = bool("videoClickRipple", false)
        videoCursorShape = defaults.string(forKey: "videoCursorShape").flatMap(CursorStyle.Shape.init) ?? .recorded
        videoCursorColor = defaults.data(forKey: "videoCursorColor").flatMap { try? JSONDecoder().decode(CursorColor.self, from: $0) }.flatMap { $0.isValid ? $0 : nil }
        videoCursorHidesIdle = bool("videoCursorHidesIdle", false)
        videoMotionBlur = bool("videoMotionBlur", false)
        videoMotionBlurStrength = min(max(defaults.object(forKey: "videoMotionBlurStrength") as? Double ?? 0.5, 0), 1)
        videoAutoZoom = bool("videoAutoZoom", true)
        videoZoomDepth = defaults.object(forKey: "videoZoomDepth") as? Double ?? 2
        videoBackdrop = defaults.data(forKey: "videoBackdrop").flatMap { try? JSONDecoder().decode(BeautifyStyle.self, from: $0) }
            ?? BeautifyStyle(padding: 72, background: .wallpaper("dawn"), cornerRadius: 12, shadow: true)
        historyLimit = defaults.object(forKey: "historyLimit") as? Int ?? 100
        historyRetention = HistoryRetention(days: defaults.object(forKey: "historyRetentionDays") as? Int ?? 0)
        historyTextSearch = bool("historyTextSearch", true)
        recentAnnotationColors = defaults.data(forKey: "recentAnnotationColors").flatMap { try? JSONDecoder().decode([RGBAColor].self, from: $0) } ?? []
        savedAnnotationColors = defaults.data(forKey: "savedAnnotationColors").flatMap { try? JSONDecoder().decode([RGBAColor].self, from: $0) } ?? []
        beautifyPresets = defaults.data(forKey: "beautifyPresets").flatMap { try? JSONDecoder().decode(BeautifyPresetLibrary.self, from: $0) } ?? .starter
        beautifyAutoApply = defaults.string(forKey: "beautifyAutoApply").flatMap(BeautifyAutoApply.init) ?? .never
        beautifyAutoApplyOutside = bool("beautifyAutoApplyOutside", false)
        if let values = defaults.array(forKey: "lastArea") as? [Double], values.count == 4 {
            lastArea = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
        } else {
            lastArea = nil
        }
    }
}

extension SettingsStore {
    /// The cursor a finished recording is drawn with, and the editor starts from.
    var cursorStyle: CursorStyle {
        CursorStyle(
            isVisible: recordingShowCursor, smoothing: videoCursorSmoothing, size: min(max(videoCursorSize, CursorStyle.sizeRange.lowerBound), CursorStyle.sizeRange.upperBound),
            clickRipple: videoClickRipple, shape: videoCursorShape, color: videoCursorColor, hidesWhenIdle: videoCursorHidesIdle
        )
    }

    var motionBlur: MotionBlur { MotionBlur(isOn: videoMotionBlur, strength: videoMotionBlurStrength) }

    var screenshotChoices: AfterCaptureChoices {
        AfterCaptureChoices(
            showQuickAccess: afterCaptureShowQuickAccess, copy: afterCaptureCopy, save: afterCaptureSave,
            annotate: afterCaptureAnnotate, pin: afterCapturePin, upload: afterCaptureUpload
        )
    }

    var recordingChoices: AfterCaptureChoices {
        AfterCaptureChoices(showQuickAccess: afterRecordingShowQuickAccess, copy: afterRecordingCopy, save: afterRecordingSave, upload: afterRecordingUpload)
    }

    /// The upload destination as typed in Settings, not yet checked.
    var uploadDestination: UploadDestination {
        UploadDestination(
            endpoint: uploadEndpoint, region: uploadRegion, bucket: uploadBucket, accessKeyID: uploadAccessKeyID, prefix: uploadPrefix,
            publicBaseURL: uploadPublicURL, addressing: uploadAddressing, linkLifetime: uploadLinkLifetime
        )
    }

    var filenameTimeZone: TimeZone {
        filenameUsesUTC ? TimeZone(identifier: "UTC") ?? .gmt : .current
    }

    /// The name the template gives a file saved now, with the counter as it stands.
    func expandedFilename(date: Date = Date()) -> String {
        FilenameTemplate(filenameTemplate).expand(date: date, timeZone: filenameTimeZone, counter: filenameCounter)
    }

    /// Moves the counter on after a save to the folder, when the template uses it.
    func advanceFilenameCounter() {
        guard FilenameTemplate(filenameTemplate).usesCounter else { return }
        filenameCounter = filenameCounter == Int.max ? 0 : filenameCounter + 1
    }

    /// The UserDefaults this store reads and writes, for backups.
    var storage: UserDefaults { defaults }

    /// The default preset's style when the auto-apply setting covers this capture.
    func autoBeautifyStyle(for capture: Capture) -> BeautifyStyle? {
        guard capture.isFresh, !capture.skipsAutoStyle, capture.unstyled == nil, capture.image != nil, let preset = beautifyPresets.defaultPreset else { return nil }
        switch beautifyAutoApply {
        case .never: return nil
        case .windows: return capture.isWindow ? preset.style : nil
        case .all: return preset.style
        }
    }
}
