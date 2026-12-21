import AVFoundation

enum Microphones {
    struct Device: Equatable {
        var id: String
        var name: String
    }

    static var all: [Device] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
            .devices.map { Device(id: $0.uniqueID, name: $0.localizedName) }
    }

    static var systemDefault: Device? {
        AVCaptureDevice.default(for: .audio).map { Device(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// How many channels the device delivers in its current format; 1 when it can't say.
    static func channelCount(of id: String) -> Int {
        guard let device = AVCaptureDevice(uniqueID: id),
              let format = device.activeFormat.formatDescription.audioStreamBasicDescription else { return 1 }
        return max(1, Int(format.mChannelsPerFrame))
    }

    /// The chosen microphone when it's still connected, otherwise the system default.
    static func resolve(_ id: String?) -> Device? {
        if let id, let device = all.first(where: { $0.id == id }) { return device }
        return systemDefault
    }
}
