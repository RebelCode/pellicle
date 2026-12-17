import AppKit

final class RecordingController {
    static let shared = RecordingController()

    private(set) var isRecording = false

    func start(gif: Bool) {
        HUD.show(gif ? "GIF recording is coming soon" : "Screen recording is coming soon", symbol: "record.circle")
    }

    func stop() {
        isRecording = false
    }
}
