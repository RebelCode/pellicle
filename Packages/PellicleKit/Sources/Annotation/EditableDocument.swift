import Foundation

/// The saved form of an annotation document. The version lets files from older builds keep opening and makes a
/// build refuse files from a newer one rather than read them half way.
public struct EditableDocument: Codable, Sendable, Equatable {
    public static let currentVersion = 1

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
            return document.sanitized()
        case let version? where version > currentVersion:
            throw ReadError.newerVersion(version)
        case let version? where version < 1:
            throw ReadError.damaged
        default:
            guard let saved = try? decoder.decode(EditableDocument.self, from: data) else { throw ReadError.damaged }
            return saved.document.sanitized()
        }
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

    public enum WriteError: Error, Equatable {
        case missingImage
        case tooLarge
    }

    public struct Contents {
        public var document: AnnotationDocument
        /// Nil when the package has lost its image.
        public var image: Data?
        /// The picture behind a beautified document, when it has one.
        public var background: Data?
    }

    /// Refuses anything read(from:) would refuse, so a save never leaves a package that opens without its image
    /// or background, and never replaces a good package with one that can't open.
    public static func write(document: AnnotationDocument, image: Data, background: Data? = nil, to url: URL) throws {
        let json = try EditableDocument.encode(document)
        guard !image.isEmpty else { throw WriteError.missingImage }
        guard json.count <= maxDocumentBytes, image.count <= maxImageBytes, (background?.count ?? 0) <= maxBackgroundBytes else {
            throw WriteError.tooLarge
        }
        var files = [
            documentName: FileWrapper(regularFileWithContents: json),
            imageName: FileWrapper(regularFileWithContents: image),
        ]
        if let background, !background.isEmpty { files[backgroundName] = FileWrapper(regularFileWithContents: background) }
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
            (
                document: try contents(of: documentName, in: folder, limit: maxDocumentBytes, afterOpening: afterOpening),
                image: try contents(of: imageName, in: folder, limit: maxImageBytes, afterOpening: afterOpening),
                background: try contents(of: backgroundName, in: folder, limit: maxBackgroundBytes, afterOpening: afterOpening)
            )
        }
        var opened = stat(), current = stat()
        guard fstat(folder, &opened) == 0, stat(url.path, &current) == 0 else { throw EditableDocument.ReadError.unreadable }
        guard opened.st_dev == current.st_dev, opened.st_ino == current.st_ino else { return nil }
        let read = try files.get()
        guard let document = read.document else { throw EditableDocument.ReadError.damaged }
        return Contents(document: try EditableDocument.decode(document), image: read.image, background: read.background)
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
