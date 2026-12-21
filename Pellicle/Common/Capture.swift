import Annotation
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
    /// Straight from the screen, so the default beautify preset may apply; files and history entries aren't.
    var isFresh = false
    var isWindow = false
    /// Shift was held as the capture was taken: the default preset leaves it alone.
    var skipsAutoStyle = false
    /// The capture as taken, before a preset's background was rendered into it. The editor reopens this with the style.
    var unstyled: Unstyled?

    struct Unstyled {
        let image: CGImage
        let style: BeautifyStyle
        let sourceRect: CGRect?
    }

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

    /// Renders the style into the image, keeping the original so the editor can still change or remove it.
    mutating func applyStyle(_ style: BeautifyStyle) {
        guard case .image(let current, let scale) = kind else { return }
        let image = unstyled?.image ?? current
        let source = unstyled.map { $0.sourceRect } ?? sourceRect
        var document = AnnotationDocument(image: image, scale: scale)
        document.style = style
        document.style.enabled = true
        guard let styled = AnnotationRenderer.render(document, baseImage: image) else { return }
        unstyled = Unstyled(image: image, style: document.style, sourceRect: source)
        kind = .image(styled, scale: scale)
        if let source {
            // A pin of the framed capture still lines the capture up with where it was taken.
            let layout = AnnotationRenderer.layout(for: document)
            sourceRect = CGRect(origin: CGPoint(x: source.minX - layout.imageRect.minX, y: source.minY - layout.imageRect.minY), size: layout.canvasSize)
        }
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
