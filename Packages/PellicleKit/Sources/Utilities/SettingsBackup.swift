import Foundation

/// A settings backup: Pellicle's preferences and the background pictures its presets use, in one property list.
public enum SettingsBackup {
    public static let fileExtension = "pellicle-settings"
    public static let format = "com.rebelcode.pellicle.settings"
    public static let version = 1
    public static let maxPictures = 200
    public static let maxPictureBytes = 50 << 20

    public struct Contents {
        public var preferences: [String: Any]
        public var pictures: [String: Data]
        public var appVersion: String?
        public var exportedAt: Date?

        public init(preferences: [String: Any], pictures: [String: Data] = [:], appVersion: String? = nil, exportedAt: Date? = nil) {
            self.preferences = preferences
            self.pictures = pictures
            self.appVersion = appVersion
            self.exportedAt = exportedAt
        }
    }

    public enum Failure: LocalizedError, Equatable {
        case notABackup
        case newerVersion(Int)

        public var errorDescription: String? {
            switch self {
            case .notABackup: "That file isn\u{2019}t a Pellicle settings backup."
            case .newerVersion: "That backup comes from a newer version of Pellicle. Update Pellicle, then import it again."
            }
        }
    }

    /// Keys this Mac or this launch sets for itself rather than a choice someone made: window positions, system
    /// and updater state, where the last area sat on these displays, and whether onboarding ran.
    public static func isPortable(_ key: String) -> Bool {
        let systemPrefixes = ["NS", "Apple", "com.apple.", "SU", "WebKit", "_"]
        guard !key.isEmpty, !systemPrefixes.contains(where: key.hasPrefix) else { return false }
        return !["lastArea", "hasCompletedOnboarding"].contains(key)
    }

    /// The portable preferences out of a whole defaults domain.
    public static func portable(_ domain: [String: Any]) -> [String: Any] {
        domain.filter { isPortable($0.key) }
    }

    /// A background picture name as Pellicle stores it: a plain file name with an image extension, nothing that
    /// could step out of the pictures folder.
    public static func isSafePictureName(_ name: String) -> Bool {
        let allowed: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "webp", "tif", "tiff", "gif"]
        let fileExtension = (name as NSString).pathExtension.lowercased()
        return !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\") && !name.contains(":")
            && name.count <= 120 && allowed.contains(fileExtension) && name.count > fileExtension.count + 1
    }

    public static func encode(_ contents: Contents) throws -> Data {
        var root: [String: Any] = [
            "format": format,
            "version": version,
            "preferences": portable(contents.preferences),
            "pictures": contents.pictures.filter { isSafePictureName($0.key) && $0.value.count <= maxPictureBytes },
        ]
        if let appVersion = contents.appVersion { root["appVersion"] = appVersion }
        if let exportedAt = contents.exportedAt { root["exportedAt"] = exportedAt }
        return try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
    }

    /// Reads a backup, keeping only portable preferences and safely named pictures.
    public static func decode(_ data: Data) throws -> Contents {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              root["format"] as? String == format, let preferences = root["preferences"] as? [String: Any] else {
            throw Failure.notABackup
        }
        let fileVersion = root["version"] as? Int ?? 0
        guard fileVersion >= 1 else { throw Failure.notABackup }
        guard fileVersion <= version else { throw Failure.newerVersion(fileVersion) }
        let pictures = (root["pictures"] as? [String: Data] ?? [:])
            .filter { isSafePictureName($0.key) && $0.value.count <= maxPictureBytes }
            .sorted { $0.key < $1.key }
            .prefix(maxPictures)
        return Contents(
            preferences: portable(preferences),
            pictures: Dictionary(uniqueKeysWithValues: pictures.map { ($0.key, $0.value) }),
            appVersion: root["appVersion"] as? String,
            exportedAt: root["exportedAt"] as? Date
        )
    }
}
