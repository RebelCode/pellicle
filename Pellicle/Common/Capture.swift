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

    init(kind: Kind, fileURL: URL? = nil, sourceRect: CGRect? = nil, createdAt: Date = Date()) {
        id = UUID()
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

    var isVideo: Bool {
        if case .video = kind { return true }
        return false
    }
}
