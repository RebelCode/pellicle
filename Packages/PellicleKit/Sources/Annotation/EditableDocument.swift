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

    /// Reads every version this build knows, including the bare document JSON written before versions existed.
    public static func decode(_ data: Data) throws -> AnnotationDocument {
        let decoder = JSONDecoder()
        guard let probe = try? decoder.decode(VersionProbe.self, from: data) else { throw ReadError.damaged }
        switch probe.version {
        case nil:
            guard let document = try? decoder.decode(AnnotationDocument.self, from: data) else { throw ReadError.damaged }
            return document
        case let version? where version > currentVersion:
            throw ReadError.newerVersion(version)
        case let version? where version < 1:
            throw ReadError.damaged
        default:
            guard let saved = try? decoder.decode(EditableDocument.self, from: data) else { throw ReadError.damaged }
            return saved.document
        }
    }

    private struct VersionProbe: Decodable {
        var version: Int?
    }
}

/// A .pellicle document: a folder package holding the base image as a lossless PNG next to the annotations, so
/// every item stays editable wherever the file goes.
public enum PellicleDocumentPackage {
    public static let fileExtension = "pellicle"
    public static let typeIdentifier = "com.rebelcode.pellicle.document"
    static let documentName = "document.json"
    static let imageName = "image.png"

    public struct Contents {
        public var document: AnnotationDocument
        /// Nil when the package has lost its image.
        public var image: Data?
    }

    public static func write(document: AnnotationDocument, image: Data, to url: URL) throws {
        let package = FileWrapper(directoryWithFileWrappers: [
            documentName: FileWrapper(regularFileWithContents: try EditableDocument.encode(document)),
            imageName: FileWrapper(regularFileWithContents: image),
        ])
        try package.write(to: url, options: .atomic, originalContentsURL: nil)
    }

    public static func read(from url: URL) throws -> Contents {
        guard let wrapper = try? FileWrapper(url: url, options: .immediate), wrapper.isDirectory,
              let data = wrapper.fileWrappers?[documentName]?.regularFileContents else { throw EditableDocument.ReadError.damaged }
        let image = wrapper.fileWrappers?[imageName]?.regularFileContents
        return Contents(document: try EditableDocument.decode(data), image: image?.isEmpty == false ? image : nil)
    }
}
