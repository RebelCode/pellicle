import CoreGraphics
import Foundation
import Imaging

struct Capture: Identifiable {
    enum Kind {
        case image(CGImage, scale: CGFloat)
        case video(URL, gifURL: URL?)
    }

    let id: UUID
    let createdAt: Date
    var kind: Kind
    var fileURL: URL?
    var sourceRect: CGRect?

    init(id: UUID = UUID(), kind: Kind, fileURL: URL? = nil, sourceRect: CGRect? = nil, createdAt: Date = Date()) {
        self.id = id
        self.createdAt = createdAt
        self.kind = kind
        self.fileURL = fileURL
        self.sourceRect = sourceRect
    }

    init?(contentsOf url: URL) {
        guard let loaded = ImageEncoder.load(contentsOf: url) else { return nil }
        self.init(kind: .image(loaded.image, scale: loaded.scale), fileURL: url)
    }

    var image: CGImage? {
        if case .image(let image, _) = kind { return image }
        return nil
    }

    var scale: CGFloat {
        if case .image(_, let scale) = kind { return scale }
        return 1
    }

    /// The file a video capture hands to Copy, Save and drag: the GIF once there is one, otherwise the recording.
    var mediaURL: URL? {
        if case .video(let video, let gif) = kind { return gif ?? video }
        return nil
    }

    var isGIF: Bool {
        if case .video(_, let gif) = kind { return gif != nil }
        return false
    }

    var isVideo: Bool {
        if case .video = kind { return true }
        return false
    }
}
