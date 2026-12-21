import Foundation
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
}

extension AfterCaptureAction {
    var title: String {
        switch self {
        case .copy: "Copy"
        case .save: "Save"
        case .annotate: "Annotate"
        case .pin: "Pin"
        }
    }
}
