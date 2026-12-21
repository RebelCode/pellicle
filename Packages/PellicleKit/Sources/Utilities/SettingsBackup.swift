import Foundation

/// A settings backup: Pellicle's preferences, its shortcuts and the background pictures its presets use, in one
/// property list. Only settings listed in a Schema travel, each checked against its type and range on the way in,
/// so a crafted file can't switch on anything a person has to turn on themselves or plant values Pellicle never writes.
public enum SettingsBackup {
    public static let fileExtension = "pellicle-settings"
    public static let format = "com.rebelcode.pellicle.settings"
    public static let version = 1
    public static let maxFileBytes = 64 << 20
    public static let maxPictures = 100
    public static let maxPictureBytes = 16 << 20
    /// KeyboardShortcuts keeps each shortcut under this prefix plus the shortcut's name.
    public static let shortcutPrefix = "KeyboardShortcuts_"

    public struct Contents {
        public var preferences: [String: Any]
        public var pictures: [String: Data]
        /// The save folder, applied only after the person sees it and only when it's a folder they can write to.
        public var saveFolder: String?
        public var appVersion: String?
        public var exportedAt: Date?

        public init(preferences: [String: Any], pictures: [String: Data] = [:], saveFolder: String? = nil, appVersion: String? = nil, exportedAt: Date? = nil) {
            self.preferences = preferences
            self.pictures = pictures
            self.saveFolder = saveFolder
            self.appVersion = appVersion
            self.exportedAt = exportedAt
        }
    }

    public enum Failure: LocalizedError, Equatable {
        case notABackup
        case tooLarge
        case newerVersion(Int)

        public var errorDescription: String? {
            switch self {
            case .notABackup: "That file isn\u{2019}t a Pellicle settings backup."
            case .tooLarge: "That file is too large to be a Pellicle settings backup."
            case .newerVersion: "That backup comes from a newer version of Pellicle. Update Pellicle, then import it again."
            }
        }
    }

    /// What one setting may hold.
    public enum Rule: Sendable {
        case bool
        case int(ClosedRange<Int>)
        case intChoice(Set<Int>)
        case double(ClosedRange<Double>)
        case text(maxLength: Int)
        case choice(Set<String>)
        /// Text the check accepts, for values with an open-ended form.
        case matching(@Sendable (String) -> Bool)
        case choices(Set<String>)
        case point(ClosedRange<Double>)
        /// JSON of at most this many bytes whose top level is an array, or an object when `object` is true.
        case json(maxBytes: Int, object: Bool)

        func accepts(_ value: Any) -> Bool {
            switch self {
            case .bool:
                return (value as? NSNumber).map(Self.isBool) == true
            case .int(let range):
                guard let number = value as? NSNumber, !Self.isBool(number), Self.isWhole(number) else { return false }
                return range.contains(number.intValue)
            case .intChoice(let allowed):
                guard let number = value as? NSNumber, !Self.isBool(number), Self.isWhole(number) else { return false }
                return allowed.contains(number.intValue)
            case .double(let range):
                guard let number = value as? NSNumber, !Self.isBool(number) else { return false }
                return number.doubleValue.isFinite && range.contains(number.doubleValue)
            case .text(let maxLength):
                guard let text = value as? String else { return false }
                return text.count <= maxLength && !text.contains("\u{0}")
            case .choice(let allowed):
                return (value as? String).map(allowed.contains) == true
            case .matching(let accepts):
                return (value as? String).map(accepts) == true
            case .choices(let allowed):
                guard let list = value as? [Any], list.count <= allowed.count else { return false }
                return list.allSatisfy { ($0 as? String).map(allowed.contains) == true }
            case .point(let range):
                guard let list = value as? [Any], list.count == 2 else { return false }
                return list.allSatisfy { item in
                    guard let number = item as? NSNumber, !Self.isBool(number) else { return false }
                    return number.doubleValue.isFinite && range.contains(number.doubleValue)
                }
            case .json(let maxBytes, let object):
                guard let data = value as? Data, data.count <= maxBytes,
                      let parsed = try? JSONSerialization.jsonObject(with: data) else { return false }
                return object ? parsed is [String: Any] : parsed is [Any]
            }
        }

        private static func isBool(_ number: NSNumber) -> Bool {
            CFGetTypeID(number) == CFBooleanGetTypeID()
        }

        private static func isWhole(_ number: NSNumber) -> Bool {
            let value = number.doubleValue
            return value.isFinite && value.rounded() == value && abs(value) < 9e15
        }
    }

    public struct Schema: Sendable {
        public var rules: [String: Rule]
        /// Names of the shortcuts that may come in, without the prefix.
        public var shortcuts: Set<String>

        public init(rules: [String: Rule], shortcuts: Set<String>) {
            self.rules = rules
            self.shortcuts = shortcuts
        }

        /// True when the key may travel and the value fits its rule.
        public func accepts(key: String, value: Any) -> Bool {
            if key.hasPrefix(SettingsBackup.shortcutPrefix) {
                return shortcuts.contains(String(key.dropFirst(SettingsBackup.shortcutPrefix.count))) && Self.isShortcut(value)
            }
            guard !SettingsBackup.leftOut.contains(key) else { return false }
            return rules[key]?.accepts(value) == true
        }

        /// A stored shortcut: false when it was cleared, otherwise KeyboardShortcuts' small JSON object.
        static func isShortcut(_ value: Any) -> Bool {
            if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return !number.boolValue }
            guard let text = value as? String, text.utf8.count <= 200,
                  let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
                  Set(object.keys).isSubset(of: ["carbonKeyCode", "carbonModifiers"]),
                  let code = object["carbonKeyCode"] as? Int, (0...0xFFFF).contains(code) else { return false }
            return (object["carbonModifiers"] as? Int).map { (0...0xFFFF).contains($0) } ?? (object["carbonModifiers"] == nil)
        }

        /// The settings that travel, from a whole defaults domain or a backup.
        public func filter(_ preferences: [String: Any]) -> [String: Any] {
            preferences.filter { accepts(key: $0.key, value: $0.value) }
        }
    }

    /// A background picture name as Pellicle stores it: a plain file name with an image extension, nothing that
    /// could step out of the pictures folder.
    public static func isSafePictureName(_ name: String) -> Bool {
        let allowed: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "webp", "tif", "tiff", "gif"]
        let fileExtension = (name as NSString).pathExtension.lowercased()
        return !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\") && !name.contains(":")
            && name.count <= 120 && allowed.contains(fileExtension) && name.count > fileExtension.count + 1
    }

    /// An absolute folder path with nothing odd in it; whether it exists and can be written to is the app's check.
    public static func isPlausibleFolderPath(_ path: String) -> Bool {
        path.hasPrefix("/") && path.utf8.count <= 1024 && !path.contains("\u{0}") && !path.split(separator: "/").contains("..")
    }

    public static func encode(_ contents: Contents, schema: Schema = .pellicle) throws -> Data {
        var root: [String: Any] = [
            "format": format,
            "version": version,
            "preferences": schema.filter(contents.preferences),
            "pictures": contents.pictures.filter { isSafePictureName($0.key) && $0.value.count <= maxPictureBytes },
        ]
        if let saveFolder = contents.saveFolder, isPlausibleFolderPath(saveFolder) { root["saveFolder"] = saveFolder }
        if let appVersion = contents.appVersion { root["appVersion"] = appVersion }
        if let exportedAt = contents.exportedAt { root["exportedAt"] = exportedAt }
        return try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
    }

    /// Reads a backup, keeping only the settings the schema lists with values that fit, safely named pictures and
    /// a plausible save folder; everything else in the file is dropped.
    public static func decode(_ data: Data, schema: Schema = .pellicle) throws -> Contents {
        guard data.count <= maxFileBytes else { throw Failure.tooLarge }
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
            preferences: schema.filter(preferences),
            pictures: Dictionary(uniqueKeysWithValues: pictures.map { ($0.key, $0.value) }),
            saveFolder: (root["saveFolder"] as? String).flatMap { isPlausibleFolderPath($0) ? $0 : nil },
            appVersion: (root["appVersion"] as? String).map { String($0.prefix(40)) },
            exportedAt: root["exportedAt"] as? Date
        )
    }
}

extension SettingsBackup {
    /// Settings that never travel in a backup, and that the schema below must not list: switches a person must
    /// turn on themselves (URL automation, reading screenshot text for search), state about this Mac (the last
    /// area, onboarding), the save folder, which travels on its own, and everything about uploading. A backup
    /// that set the upload destination or switched on uploading after each capture could send every capture
    /// to someone else's storage, so a person sets those on each Mac. The secret key is never in settings at all.
    public static let leftOut: Set<String> = [
        "allowURLAutomation", "historyTextSearch", "lastArea", "hasCompletedOnboarding", "saveFolder",
        "uploadEndpoint", "uploadRegion", "uploadBucket", "uploadAccessKeyID", "uploadPrefix", "uploadPublicURL",
        "uploadAddressing", "uploadLinkLifetime", "uploadRandomNames", "afterCaptureUpload", "afterRecordingUpload",
    ]
}

extension SettingsBackup.Schema {
    /// Every setting a backup carries; SettingsBackup.leftOut lists the ones kept out on purpose. The app's
    /// self-test checks the choice lists against its enums.
    public static let pellicle = SettingsBackup.Schema(
        rules: [
            "afterCaptureShowQuickAccess": .bool, "afterCaptureCopy": .bool, "afterCaptureSave": .bool,
            "afterCaptureAnnotate": .bool, "afterCapturePin": .bool,
            "afterRecordingShowQuickAccess": .bool, "afterRecordingCopy": .bool, "afterRecordingSave": .bool,
            "includeWindowShadow": .bool, "hideDesktopIcons": .bool,
            "captureCursor": .bool, "snapToWindowEdges": .bool, "cropNotch": .bool, "textCaptureDetectsLinks": .bool,
            "savedAnnotationColors": .json(maxBytes: 64 << 10, object: false),
            "captureScale": .choice(["native", "oneX"]),
            "imageFormat": .choice(["png", "jpeg", "webp", "heic"]),
            "jpegQuality": .double(0.3...1),
            "askForName": .bool,
            "selfTimerSeconds": .int(1...99),
            "allInOneMode": .choice(Set(CaptureMode.allCases.map(\.rawValue))),
            "allInOneTimer": .int(0...99),
            "filenameTemplate": .text(maxLength: 300),
            "filenameUsesUTC": .bool,
            "filenameCounter": .int(0...999_999_999),
            "convertToSRGB": .bool,
            "videoCursorSmoothing": .bool, "videoClickRipple": .bool, "videoAutoZoom": .bool, "videoZoomDepth": .double(1.25...4),
            "videoCursorSize": .double(0.5...3), "videoCursorShape": .choice(["recorded", "arrow", "dot", "highlight"]),
            "videoCursorColor": .json(maxBytes: 256, object: true), "videoCursorHidesIdle": .bool,
            "videoMotionBlur": .bool, "videoMotionBlurStrength": .double(0...1),
            "suppressedWarnings": .choices(["discardRecording", "restartRecording", "quitWhileRecording", "moveToTrash"]),
            "playSound": .bool, "confirmSelectionOnRelease": .bool, "freezeScreen": .bool,
            "quickAccessCorner": .choice(Set(QuickAccessCorner.allCases.map(\.rawValue))),
            "quickAccessAutoClose": .int(0...3600),
            "quickAccessSize": .choice(Set(QuickAccessSize.allCases.map(\.rawValue))),
            "showMenuBarIcon": .bool,
            "quickAccessDisplay": .matching({ $0.utf8.count <= 256 && QuickAccessDisplay(rawValue: $0) != nil }),
            "pinShowsBorder": .bool,
            "recordingResolution": .choice(["native", "oneX", "p2160", "p1440", "p1080", "p720"]),
            "recordingMonoAudio": .bool, "recordingSilenceWarning": .bool, "recordingDimWhilePaused": .bool,
            "recordingClickStyle": .json(maxBytes: 4 << 10, object: true),
            "recordingKeystrokePosition": .choice(["topLeft", "top", "topRight", "bottomLeft", "bottom", "bottomRight"]),
            "recordingKeystrokeSize": .choice(["small", "medium", "large"]),
            "recordingKeystrokeStyle": .choice(["dark", "light"]),
            "videoBackdrop": .json(maxBytes: 64 << 10, object: true),
            "recordingCodec": .choice(["h264", "hevc"]),
            "recordingFPS": .int(1...240),
            "recordingShowCursor": .bool, "recordingHighlightClicks": .bool, "recordingSystemAudio": .bool, "recordingMicrophone": .bool,
            "recordingMicrophoneID": .text(maxLength: 512),
            "recordingCountdown": .int(0...99),
            "recordingCamera": .bool,
            "recordingCameraID": .text(maxLength: 512),
            "recordingCameraShape": .choice(["circle", "roundedRect"]),
            "recordingCameraSize": .choice(["small", "medium", "large"]),
            "recordingCameraMirror": .bool,
            "recordingCameraAnchor": .point(0...1),
            "recordingKeystrokes": .bool,
            "recordingKeystrokeMode": .choice(["shortcuts", "allKeys"]),
            "recordingHideNotifications": .bool,
            "gifFPS": .int(1...60),
            "gifMaxWidth": .int(64...8192),
            "recentAnnotationColors": .json(maxBytes: 64 << 10, object: false),
            "videoExportFormat": .choice(["mp4", "gif"]),
            "videoExportCodec": .choice(["h264", "hevc"]),
            "videoExportQuality": .choice(["high", "medium", "small"]),
            "videoExportShortSide": .int(0...8192),
            "beautifyPresets": .json(maxBytes: 1 << 20, object: true),
            "beautifyAutoApply": .choice(["never", "windows", "all"]),
            "beautifyAutoApplyOutside": .bool,
            "historyLimit": .int(0...100_000),
            "historyRetentionDays": .intChoice(Set(HistoryRetention.allCases.map(\.rawValue))),
        ],
        shortcuts: [
            "captureArea", "captureFullscreen", "captureWindow", "capturePreviousArea", "captureText", "recordScreen",
            "captureScrolling", "allInOne", "selfTimer", "captureAreaCopy", "captureAreaSave", "captureAreaAnnotate",
            "captureAreaPin", "recordGIF", "pauseRecording", "togglePins", "closeAllPins", "restoreQuickAccess",
            "toggleQuickAccess", "saveAllQuickAccess", "closeAllQuickAccess", "toggleCameraFullFrame", "captureTextWithoutLineBreaks",
        ]
    )
}
