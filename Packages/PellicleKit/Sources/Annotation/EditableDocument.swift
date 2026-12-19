import Foundation

/// The saved form of an annotation document. The version lets files from older builds keep opening and makes a
/// build refuse files from a newer one rather than read them half way.
public struct EditableDocument: Codable, Sendable, Equatable {
    public static let currentVersion = 1

    public enum ReadError: Error, Equatable {
        case damaged
        case newerVersion(Int)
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

    public struct Contents {
        public var document: AnnotationDocument
        /// Nil when the package has lost its image.
        public var image: Data?
        /// The picture behind a beautified document, when it has one.
        public var background: Data?
    }

    public static func write(document: AnnotationDocument, image: Data, background: Data? = nil, to url: URL) throws {
        var files = [
            documentName: FileWrapper(regularFileWithContents: try EditableDocument.encode(document)),
            imageName: FileWrapper(regularFileWithContents: image),
        ]
        if let background { files[backgroundName] = FileWrapper(regularFileWithContents: background) }
        try FileWrapper(directoryWithFileWrappers: files).write(to: url, options: .atomic, originalContentsURL: nil)
    }

    /// Reads only the files a package is made of, each a regular file within its size limit. Links, and anything
    /// else in the folder, are left alone.
    public static func read(from url: URL) throws -> Contents {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
              let data = contents(of: documentName, in: url, limit: maxDocumentBytes) else { throw EditableDocument.ReadError.damaged }
        return Contents(
            document: try EditableDocument.decode(data),
            image: contents(of: imageName, in: url, limit: maxImageBytes),
            background: contents(of: backgroundName, in: url, limit: maxBackgroundBytes)
        )
    }

    private static func contents(of name: String, in package: URL, limit: Int) -> Data? {
        let descriptor = open(package.appendingPathComponent(name).path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= limit,
              let data = try? handle.read(upToCount: limit + 1), !data.isEmpty, data.count <= limit else { return nil }
        return data
    }
}
