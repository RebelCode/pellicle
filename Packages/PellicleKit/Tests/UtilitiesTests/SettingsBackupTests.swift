import Foundation
import Testing
import Utilities

struct SettingsBackupTests {
    private let domain: [String: Any] = [
        "imageFormat": "webp",
        "historyLimit": 250,
        "playSound": false,
        "beautifyPresets": Data([1, 2, 3]),
        "KeyboardShortcuts_captureArea": "{\"carbonKeyCode\":21}",
        "NSWindow Frame Settings": "1 2 3 4",
        "SUHasLaunchedBefore": true,
        "AppleLanguages": ["en"],
        "lastArea": [1.0, 2.0, 3.0, 4.0],
        "hasCompletedOnboarding": true,
    ]

    @Test func roundTripKeepsChoicesAndDropsMachineState() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let data = try SettingsBackup.encode(.init(preferences: domain, pictures: ["A1.png": png], appVersion: "1.2", exportedAt: Date(timeIntervalSince1970: 0)))
        let contents = try SettingsBackup.decode(data)
        #expect(Set(contents.preferences.keys) == ["imageFormat", "historyLimit", "playSound", "beautifyPresets", "KeyboardShortcuts_captureArea"])
        #expect(contents.preferences["imageFormat"] as? String == "webp")
        #expect(contents.preferences["historyLimit"] as? Int == 250)
        #expect(contents.preferences["playSound"] as? Bool == false)
        #expect(contents.preferences["beautifyPresets"] as? Data == Data([1, 2, 3]))
        #expect(contents.pictures == ["A1.png": png])
        #expect(contents.appVersion == "1.2")
        #expect(contents.exportedAt == Date(timeIntervalSince1970: 0))
    }

    @Test func otherFilesAreRefused() throws {
        #expect(throws: SettingsBackup.Failure.notABackup) { try SettingsBackup.decode(Data("hello".utf8)) }
        let plist = try PropertyListSerialization.data(fromPropertyList: ["imageFormat": "png"], format: .xml, options: 0)
        #expect(throws: SettingsBackup.Failure.notABackup) { try SettingsBackup.decode(plist) }
        let newer = try PropertyListSerialization.data(
            fromPropertyList: ["format": SettingsBackup.format, "version": 9, "preferences": [String: Any]()], format: .binary, options: 0
        )
        #expect(throws: SettingsBackup.Failure.newerVersion(9)) { try SettingsBackup.decode(newer) }
    }

    @Test func pictureNamesThatEscapeAreDropped() throws {
        let root: [String: Any] = [
            "format": SettingsBackup.format, "version": 1, "preferences": ["playSound": true],
            "pictures": ["../evil.png": Data([1]), "a/b.png": Data([1]), ".hidden.png": Data([1]), "run.sh": Data([1]), "ok.jpg": Data([2])],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        #expect(try SettingsBackup.decode(data).pictures == ["ok.jpg": Data([2])])
    }

    @Test func portableKeys() {
        #expect(SettingsBackup.isPortable("filenameTemplate"))
        #expect(SettingsBackup.isPortable("KeyboardShortcuts_allInOne"))
        #expect(!SettingsBackup.isPortable("NSNavLastRootDirectory"))
        #expect(!SettingsBackup.isPortable("SULastCheckTime"))
        #expect(!SettingsBackup.isPortable("lastArea"))
        #expect(!SettingsBackup.isPortable(""))
    }
}
