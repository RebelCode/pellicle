import Foundation

/// The saved form of an annotation document. The version lets files from older builds keep opening and makes a
/// build refuse files from a newer one rather than read them half way.
public struct EditableDocument: Codable, Sendable, Equatable {
    /// 2 added image layers, turning the image and the added canvas. A version 1 file is the same shape without them,
    /// so it migrates by reading every field it lacks as its default.
    public static let currentVersion = 2

    public enum ReadError: Error, Equatable {
        case damaged
        case newerVersion(Int)
        /// The files couldn't be read whole: the disk failed, or something kept changing them while they were read.
        case unreadable
    }

    public var version: Int
    public var document: AnnotationDocument

    public init(document: AnnotationDocument) {
        version = Self.currentVersion
        self.document = document
    }

    public static func encode(_ document: AnnotationDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(EditableDocument(document: document))
    }

    /// Reads every version this build knows, including the bare document JSON written before versions existed,
    /// with every value brought back in range.
    public static func decode(_ data: Data) throws -> AnnotationDocument {
        let decoder = JSONDecoder()
        guard let probe = try? decoder.decode(VersionProbe.self, from: data) else { throw ReadError.damaged }
        switch probe.version {
        case nil:
            guard let document = try? decoder.decode(AnnotationDocument.self, from: data) else { throw ReadError.damaged }
            return migratedFromVersion1(document).sanitized()
        case let version? where version > currentVersion:
            throw ReadError.newerVersion(version)
        case let version? where version < 1:
            throw ReadError.damaged
        case 1:
            guard let saved = try? decoder.decode(EditableDocument.self, from: data) else { throw ReadError.damaged }
            return migratedFromVersion1(saved.document).sanitized()
        default:
            guard let saved = try? decoder.decode(EditableDocument.self, from: data) else { throw ReadError.damaged }
            return saved.document.sanitized()
        }
    }

    /// Version 1 knew no image layers, orientation or canvas. Anything a hand-edited file claims of them is dropped,
    /// so a version 1 file opens exactly as the build that wrote it showed it.
    static func migratedFromVersion1(_ document: AnnotationDocument) -> AnnotationDocument {
        var document = document
        document.items.removeAll { $0.kind == .image }
        for index in document.items.indices {
            document.items[index].imageURL = nil
            document.items[index].imageOrientation = .up
        }
        document.orientation = .up
        document.canvasPadding = .zero
        document.canvasFill = nil
        return document
    }

    private struct VersionProbe: Decodable {
        var version: Int?
    }
}

/// A .pellicle document: a folder package holding the base image as a lossless PNG next to the annotations, so
/// every item stays editable wherever the file goes. A background picture travels inside it too.
public enum PellicleDocumentPackage {
    public static let fileExtension = "pellicle"
    public static let typeIdentifier = "com.rebelcode.pellicle.document"
    static let documentName = "document.json"
    static let imageName = "image.png"
    /// The name a packaged document's background picture goes by, in place of where it lived on the sender's Mac.
    public static let backgroundName = "background"
    static let maxDocumentBytes = 16 << 20
    static let maxImageBytes = 1 << 30
    public static let maxBackgroundBytes = 64 << 20
    public static let maxLayerBytes = 64 << 20
    /// The most layer pictures one package carries.
    public static let maxLayers = 64

    public enum WriteError: Error, Equatable {
        case missingImage
        case tooLarge
        /// An image layer names a picture the package wouldn't hold.
        case missingLayer
    }

    /// The file name a layer picture goes by inside a package: its SHA-256 digest, so the same picture travels once.
    public static func layerName(digest: String) -> String? {
        let name = "layer-\(digest.lowercased()).png"
        return isLayerName(name) ? name : nil
    }

    /// Only names of this exact shape are ever opened inside a package, so a crafted name can't reach outside it.
    public static func isLayerName(_ name: String) -> Bool {
        let digest = name.utf8.dropFirst(6).dropLast(4)
        return name.utf8.count == 74 && name.hasPrefix("layer-") && name.hasSuffix(".png")
            && digest.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// The layer files a packaged document's image layers name, each once.
    static func layerNames(in document: AnnotationDocument) -> [String] {
        var seen = Set<String>()
        let names = document.items.compactMap { $0.kind == .image ? $0.imageURL?.relativeString : nil }
        return Array(names.filter { isLayerName($0) && seen.insert($0).inserted }.prefix(maxLayers))
    }

    public struct Contents {
        public var document: AnnotationDocument
        /// Nil when the package has lost its image.
        public var image: Data?
        /// The picture behind a beautified document, when it has one.
        public var background: Data?
        /// Layer pictures by their file name, as the document's image layers name them; one that is absent is left out.
        public var layers: [String: Data] = [:]
    }

    /// Refuses anything read(from:) would refuse, so a save never leaves a package that opens without its image
    /// or background, and never replaces a good package with one that can't open.
    public static func write(document: AnnotationDocument, image: Data, background: Data? = nil, layers: [String: Data] = [:], to url: URL) throws {
        let json = try EditableDocument.encode(document)
        guard !image.isEmpty else { throw WriteError.missingImage }
        guard json.count <= maxDocumentBytes, image.count <= maxImageBytes, (background?.count ?? 0) <= maxBackgroundBytes,
              layers.count <= maxLayers, layers.values.allSatisfy({ $0.count <= maxLayerBytes }) else {
            throw WriteError.tooLarge
        }
        let named = document.items.filter { $0.kind == .image }.map { $0.imageURL?.relativeString ?? "" }
        guard named.allSatisfy({ isLayerName($0) && !(layers[$0]?.isEmpty ?? true) }), layers.keys.allSatisfy(isLayerName) else {
            throw WriteError.missingLayer
        }
        var files = [
            documentName: FileWrapper(regularFileWithContents: json),
            imageName: FileWrapper(regularFileWithContents: image),
        ]
        if let background, !background.isEmpty { files[backgroundName] = FileWrapper(regularFileWithContents: background) }
        for name in Set(named) { files[name] = layers[name].map(FileWrapper.init(regularFileWithContents:)) }
        try FileWrapper(directoryWithFileWrappers: files).write(to: url, options: .atomic, originalContentsURL: nil)
    }

    /// Reads only the files a package is made of, all from the same save: a package replaced part way through is
    /// read again. A file that is absent, or a link in its place, reads as nil; a link is never followed. A file
    /// that is there but can't be used throws, so a later save can't quietly drop it.
    public static func read(from url: URL) throws -> Contents {
        try read(from: url, afterOpening: { _ in })
    }

    /// afterOpening runs once each file is open and checked, before its bytes are read; tests change files there.
    static func read(from url: URL, afterOpening: (String) -> Void) throws -> Contents {
        for _ in 0..<3 {
            if let contents = try readOnce(from: url, afterOpening: afterOpening) { return contents }
        }
        throw EditableDocument.ReadError.unreadable
    }

    /// Nil when the folder at url was replaced while its files were being read.
    private static func readOnce(from url: URL, afterOpening: (String) -> Void) throws -> Contents? {
        let folder = open(url.path, O_RDONLY | O_DIRECTORY)
        guard folder >= 0 else { throw EditableDocument.ReadError.damaged }
        defer { close(folder) }
        let files = Result {
            let json = try contents(of: documentName, in: folder, limit: maxDocumentBytes, afterOpening: afterOpening)
            let document = try json.map(EditableDocument.decode)
            var layers: [String: Data] = [:]
            for name in document.map(layerNames(in:)) ?? [] {
                layers[name] = try contents(of: name, in: folder, limit: maxLayerBytes, afterOpening: afterOpening)
            }
            return (
                document: document,
                image: try contents(of: imageName, in: folder, limit: maxImageBytes, afterOpening: afterOpening),
                background: try contents(of: backgroundName, in: folder, limit: maxBackgroundBytes, afterOpening: afterOpening),
                layers: layers
            )
        }
        var opened = stat(), current = stat()
        guard fstat(folder, &opened) == 0, stat(url.path, &current) == 0 else { throw EditableDocument.ReadError.unreadable }
        guard opened.st_dev == current.st_dev, opened.st_ino == current.st_ino else { return nil }
        let read = try files.get()
        guard let document = read.document else { throw EditableDocument.ReadError.damaged }
        return Contents(document: document, image: read.image, background: read.background, layers: read.layers)
    }

    private static func contents(of name: String, in folder: Int32, limit: Int, afterOpening: (String) -> Void) throws -> Data? {
        let descriptor = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            if errno == ENOENT || errno == ELOOP { return nil }
            throw EditableDocument.ReadError.unreadable
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw EditableDocument.ReadError.unreadable }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit else { throw EditableDocument.ReadError.damaged }
        guard info.st_size > 0 else { return nil }
        afterOpening(name)
        let size = Int(info.st_size)
        guard let data = try? handle.read(upToCount: size + 1), data.count == size else { throw EditableDocument.ReadError.unreadable }
        return data
    }
}
