import Foundation

enum AppAction {
    case captureArea
    case captureWindow
    case captureFullscreen
    case capturePreviousArea
    case captureScrolling
    case captureText
    case recordScreen
    case recordGIF
    case stopRecording
    case togglePauseRecording
    case openHistory
    case openSettings
    case openFile(URL?)
    case annotate(Capture)
    case pin(Capture)
    case togglePins
    case closeAllPins
    case restoreQuickAccess
    case editVideo(URL, createdAt: Date)
}
