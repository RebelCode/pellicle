import AppKit
import AVFoundation
import OSLog

enum Cameras {
    struct Device: Equatable {
        var id: String
        var name: String
    }

    static var all: [Device] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified)
            .devices.map { Device(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// The chosen camera when it's still connected, otherwise the first one.
    static func resolve(_ id: String?) -> Device? {
        let devices = all
        if let id, let device = devices.first(where: { $0.id == id }) { return device }
        return devices.first
    }

    enum Access {
        case granted, undetermined, denied
    }

    static var access: Access {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .granted
        case .notDetermined: .undetermined
        default: .denied
        }
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!
}

/// A capture session for one camera, started and stopped off the main thread because both calls block.
nonisolated final class CameraFeed: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.rebelcode.pellicle.camera")

    func start(deviceID: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                let session = self.session
                do {
                    guard let device = AVCaptureDevice(uniqueID: deviceID) else { throw CameraError.unavailable }
                    let input = try AVCaptureDeviceInput(device: device)
                    session.beginConfiguration()
                    let previous = session.inputs
                    previous.forEach { session.removeInput($0) }
                    guard session.canAddInput(input) else {
                        previous.forEach { session.addInput($0) }
                        session.commitConfiguration()
                        throw CameraError.unavailable
                    }
                    session.addInput(input)
                    if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
                    session.commitConfiguration()
                    session.startRunning()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        queue.async {
            self.session.stopRunning()
        }
    }

    /// Sends the camera's frames to recorder as well as the preview; false when the session won't take another output.
    func add(_ recorder: CameraRecorder) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            queue.async {
                let output = AVCaptureVideoDataOutput()
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(recorder, queue: recorder.queue)
                self.session.beginConfiguration()
                let added = self.session.canAddOutput(output)
                if added { self.session.addOutput(output) }
                self.session.commitConfiguration()
                recorder.use(clock: self.session.synchronizationClock)
                continuation.resume(returning: added)
            }
        }
    }
}

enum CameraError: LocalizedError {
    case unavailable

    var errorDescription: String? { "The camera couldn't be opened." }
}
