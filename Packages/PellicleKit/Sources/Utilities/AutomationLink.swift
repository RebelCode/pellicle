import Foundation
import UniformTypeIdentifiers

/// The routes other apps and web pages can trigger, and the one rule that guards them: with URL automation off,
/// nothing about the link is read, parsed or opened.
public enum AutomationLink {
    public static let routes: Set<String> = [
        "capture-area", "all-in-one", "self-timer", "capture-window", "capture-fullscreen", "capture-previous",
        "capture-previous-area", "capture-scrolling", "scrolling-capture", "capture-text", "record-screen", "record-gif",
        "stop-recording", "annotate", "open-annotate", "pin", "quick-access", "add-quick-access-overlay",
        "restore-recently-closed", "upload",
    ]

    public enum Decision<Value> {
        /// Not an automation route; the caller handles it some other way.
        case notAutomation
        /// URL automation is off, so the link was dropped before anything in it was looked at.
        case blocked
        case resolved(Value)
    }

    /// Calls `resolve`, which parses the link and touches files, only for an automation route that's allowed.
    public static func evaluate<Value>(route: String, allowed: Bool, resolve: () -> Value) -> Decision<Value> {
        guard routes.contains(route) else { return .notAutomation }
        guard allowed else { return .blocked }
        return .resolved(resolve())
    }
}

/// Checks a file a link names before Pellicle opens it: a local path or file URL, symlinks resolved, an existing
/// regular file of an allowed type and size.
public struct AutomationFile {
    public enum Kind: Sendable {
        case image
        case imageOrMovie

        var maxBytes: Int {
            switch self {
            case .image: 100 << 20
            case .imageOrMovie: 4 << 30
            }
        }

        func allows(_ type: UTType) -> Bool {
            switch self {
            case .image: type.conforms(to: .image)
            case .imageOrMovie: type.conforms(to: .image) || type.conforms(to: .movie)
            }
        }
    }

    public enum Failure: Error, Equatable {
        case notLocal
        case missing
        case notAFile
        case wrongType
        case tooLarge
    }

    /// What the check needs from the file system, so tests can see every access.
    public struct FileSystem: Sendable {
        public var resolve: @Sendable (URL) -> URL
        /// Whether the path is a regular file, and its size; nil when nothing is there.
        public var regularFile: @Sendable (URL) -> (isRegular: Bool, size: Int)?

        public init(resolve: @escaping @Sendable (URL) -> URL, regularFile: @escaping @Sendable (URL) -> (isRegular: Bool, size: Int)?) {
            self.resolve = resolve
            self.regularFile = regularFile
        }

        public static let live = FileSystem(
            resolve: { $0.resolvingSymlinksInPath() },
            regularFile: { url in
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
                let isRegular = attributes[.type] as? FileAttributeType == .typeRegular
                return (isRegular, (attributes[.size] as? NSNumber)?.intValue ?? 0)
            }
        )
    }

    /// The file a link's `file` value names, ready to open, or why it can't be.
    public static func validate(_ value: String, kind: Kind, fileSystem: FileSystem = .live) -> Result<URL, Failure> {
        let url: URL
        if value.hasPrefix("/") || value.hasPrefix("~") {
            url = URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
        } else if let parsed = URL(string: value), parsed.isFileURL, parsed.host == nil || parsed.host == "" || parsed.host == "localhost" {
            url = parsed
        } else {
            return .failure(.notLocal)
        }
        let resolved = fileSystem.resolve(url.standardizedFileURL)
        guard let type = UTType(filenameExtension: resolved.pathExtension), kind.allows(type) else { return .failure(.wrongType) }
        guard let info = fileSystem.regularFile(resolved) else { return .failure(.missing) }
        guard info.isRegular else { return .failure(.notAFile) }
        guard info.size <= kind.maxBytes else { return .failure(.tooLarge) }
        return .success(resolved)
    }
}
