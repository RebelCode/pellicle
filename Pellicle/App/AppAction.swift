import AppKit
import Utilities

enum AppAction {
    case captureArea
    case captureAreaThen(AfterCaptureAction)
    case captureWindow
    case captureFullscreen
    case capturePreviousArea
    case captureScrolling
    case captureText
    /// Capture Text with the lines of each paragraph run together.
    case captureTextWithoutLineBreaks
    case allInOne
    /// nil uses the self-timer length from Settings.
    case selfTimer(seconds: Int?)
    case recordScreen
    case recordGIF
    case stopRecording
    case togglePauseRecording
    case toggleCameraFullFrame
    case openHistory
    case openSettings
    case openFile(URL?)
    /// Opens the image on the clipboard in the editor.
    case openClipboard
    case annotate(Capture)
    case pin(Capture)
    case togglePins
    case closeAllPins
    case restoreQuickAccess
    case toggleQuickAccess
    case saveAllQuickAccess
    case closeAllQuickAccess
    case editVideo(URL, createdAt: Date)
    /// A capture a pellicle:// link asked for, with the area, display, cursor or action it gave.
    case automated(AutomatedCapture)
}

/// What a pellicle:// capture link asked for. Anything left nil works the way the menu command does.
struct AutomatedCapture {
    enum Kind {
        case area
        case window
        case fullscreen
        case previousArea
        case selfTimer(seconds: Int?)
        case allInOne
        case text(lineBreaks: ReadingOrder.LineBreaks)
        case scrolling(start: Bool, autoScroll: Bool)
        case recording(gif: Bool)
    }

    var kind: Kind
    /// Global points, top-left origin of the main display.
    var area: CGRect?
    var screen: NSScreen?
    /// Whether the pointer is in the shot; nil leaves it out, as the menu commands do.
    var cursor: Bool?
    var then: AfterCaptureAction?
}

extension AfterCaptureAction {
    var title: String {
        switch self {
        case .copy: "Copy"
        case .save: "Save"
        case .annotate: "Annotate"
        case .pin: "Pin"
        case .upload: "Upload"
        }
    }
}
