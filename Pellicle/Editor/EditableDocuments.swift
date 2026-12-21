import Annotation
import AppKit
import Imaging
import OSLog
import UniformTypeIdentifiers

extension UTType {
    static let pellicleDocument = UTType(exportedAs: PellicleDocumentPackage.typeIdentifier, conformingTo: .package)
}

/// Keeps every capture's annotations, so reopening it from History, the menu bar or its thumbnail brings each
/// item back editable. Edits History hasn't written yet answer first, then the copy History keeps on disk.
final class EditableDocuments {
    static let shared = EditableDocuments()

    struct Restoration {
        let baseImage: CGImage
        let document: AnnotationDocument
    }

    /// Edits History is still writing, or won't keep because History is off. An entry goes once History has it.
    private var session: [UUID: Restoration] = [:]
    /// What was last handed out for each capture, so handing out the same annotations again writes nothing.
    private var lastSaved: [UUID: AnnotationDocument] = [:]
    /// Captures whose saved annotations came from a newer Pellicle; this build leaves them as they are.
    private var keptAsIs: Set<UUID> = []

    func restoration(for capture: Capture) -> Restoration? {
        if let restoration = session[capture.id] { return restoration }
        let history = HistoryStore.shared
        // History's copy is the capture as taken; a closed card may be showing its annotated render instead.
        guard let data = try? Data(contentsOf: history.documentURL(for: capture.id)),
              let image = history.record(for: capture.id).flatMap(history.capture(for:))?.image ?? capture.unstyled?.image ?? capture.image
        else { return nil }
        do {
            let document = try EditableDocument.decode(data).keepingOwnPictures()
            guard document.fits(pixelWidth: image.width, pixelHeight: image.height) else {
                Logger.pellicle.error("Saved annotations don't match their capture, opening it without them")
                return nil
            }
            return Restoration(baseImage: image, document: document)
        } catch EditableDocument.ReadError.newerVersion {
            keptAsIs.insert(capture.id)
            HUD.show("These annotations need a newer Pellicle", symbol: "exclamationmark.triangle")
        } catch {
            Logger.pellicle.error("Saved annotations are damaged, opening the capture without them")
        }
        return nil
    }

    /// Called whenever the editor hands the image out: what was last copied, saved or dragged is what reopens.
    func save(_ document: AnnotationDocument, rendered: CGImage, baseImage: CGImage, for capture: Capture) {
        let id = capture.id
        guard !keptAsIs.contains(id) else { return }
        if document.isPlain {
            lastSaved[id] = nil
            guard session.removeValue(forKey: id) != nil || HistoryStore.shared.record(for: id)?.editedAt != nil else { return }
            HistoryStore.shared.storeDocument(nil, preview: baseImage, for: id)
            QuickAccessController.shared.updateClosedCard(id, image: baseImage, scale: document.scale)
            PinController.shared.updatePins(for: id, image: baseImage, scale: document.scale)
            return
        }
        guard lastSaved[id] != document else { return }
        lastSaved[id] = document
        session[id] = Restoration(baseImage: baseImage, document: document)
        do {
            HistoryStore.shared.storeDocument(try EditableDocument.encode(document), preview: rendered, for: id) {
                guard self.session[id]?.document == document else { return }
                self.session[id] = nil
            }
        } catch {
            Logger.pellicle.error("Couldn't encode annotations: \(error.localizedDescription, privacy: .public)")
        }
        QuickAccessController.shared.updateClosedCard(id, image: rendered, scale: document.scale)
        PinController.shared.updatePins(for: id, image: rendered, scale: document.scale)
    }

    /// Writes a .pellicle package. The file is made to be shared, so no path on this Mac goes into it: the original
    /// file's location stays out, and a background picture travels inside the package.
    func writePackage(_ document: AnnotationDocument, baseImage: CGImage, to url: URL) throws {
        var document = document.keepingOwnPictures()
        document.baseImageURL = nil
        var layers: [String: Data] = [:]
        var names: [URL: String] = [:]
        for url in document.layerImageURLs {
            guard let packaged = LayerPictures.packaged(url) else { continue }
            layers[packaged.name] = packaged.data
            names[url] = packaged.name
        }
        // A layer whose picture has gone can't travel; it's left out rather than saved pointing nowhere.
        document.items = document.items.compactMap { item in
            guard item.kind == .image else { return item }
            guard let url = item.imageURL, let name = names[url] else { return nil }
            var item = item
            item.imageURL = URL(string: name)
            return item
        }
        var background: Data?
        if case .image(let picture) = document.style.background {
            background = BeautifyImages.data(of: picture)
            document.style.background = background == nil ? BeautifyStyle().background : .image(URL(string: PellicleDocumentPackage.backgroundName)!)
        }
        try PellicleDocumentPackage.write(
            document: document, image: ImageEncoder.encode(baseImage, as: .png, scale: document.scale), background: background,
            layers: layers, to: url
        )
    }

    enum PackageError: Error {
        case damaged, newerVersion, missingImage
    }

    func readPackage(at url: URL) -> Result<Restoration, PackageError> {
        let contents: PellicleDocumentPackage.Contents
        do {
            contents = try PellicleDocumentPackage.read(from: url)
        } catch EditableDocument.ReadError.newerVersion {
            return .failure(.newerVersion)
        } catch {
            return .failure(.damaged)
        }
        guard let data = contents.image, let image = ImageEncoder.load(data: data)?.image else { return .failure(.missingImage) }
        guard contents.document.fits(pixelWidth: image.width, pixelHeight: image.height) else { return .failure(.damaged) }
        var document = contents.document
        document.baseImageURL = nil
        if case .image = document.style.background, let picture = contents.background, let kept = BeautifyImages.importImage(data: picture) {
            document.style.background = .image(kept)
        }
        var layerURLs: [String: URL] = [:]
        for (name, data) in contents.layers { layerURLs[name] = LayerPictures.importImage(data: data) }
        document.items = document.items.compactMap { item in
            guard item.kind == .image else { return item }
            guard let name = item.imageURL?.relativeString, let url = layerURLs[name] else { return nil }
            var item = item
            item.imageURL = url
            return item
        }
        return .success(Restoration(baseImage: image, document: document.keepingOwnPictures()))
    }

    #if DEBUG
    func debugKeepsImages(for id: UUID) -> Bool {
        session[id] != nil
    }

    func debugForgetSession() {
        session = [:]
        lastSaved = [:]
        keptAsIs = []
    }
    #endif
}
