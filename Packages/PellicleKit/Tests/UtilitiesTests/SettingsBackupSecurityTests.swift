import Foundation
import Testing
import Utilities

/// Crafted backups: only known settings with values of the right type and range may come in.
struct SettingsBackupSecurityTests {
    private func crafted(_ preferences: [String: Any]) throws -> [String: Any] {
        let root: [String: Any] = ["format": SettingsBackup.format, "version": 1, "preferences": preferences]
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        return try SettingsBackup.decode(data).preferences
    }

    @Test func cannotTurnOnURLAutomation() throws {
        let imported = try crafted(["allowURLAutomation": true, "playSound": true])
        #expect(imported["allowURLAutomation"] == nil)
        #expect(imported["playSound"] as? Bool == true, "control: a known setting in the same file still comes in")
    }

    @Test func cannotChangeOtherProtectedSwitches() throws {
        let imported = try crafted([
            "historyTextSearch": true, "hasCompletedOnboarding": true, "lastArea": [0.0, 0.0, 9.0, 9.0],
            "pellicleQuiet": true, "pellicleURL": "pellicle://debug/selftest", "appearance": "dark", "saveFolder": "/tmp",
        ])
        #expect(imported.isEmpty, "\(imported.keys.sorted())")
    }

    @Test func cannotSetUnknownKeys() throws {
        let imported = try crafted(["somethingNew": "x", "NSQuitAlwaysKeepsWindows": true, "SUFeedURL": "https://example.com/feed.xml", "imageFormat": "png"])
        #expect(Set(imported.keys) == ["imageFormat"])
    }

    @Test func cannotSetWrongTypedValues() throws {
        let imported = try crafted([
            "playSound": "yes",
            "historyLimit": "250",
            "selfTimerSeconds": true,
            "jpegQuality": "0.9",
            "imageFormat": 3,
            "suppressedWarnings": "moveToTrash",
            "beautifyPresets": "{}",
            "recordingCameraAnchor": ["a", "b"],
        ])
        #expect(imported.isEmpty, "\(imported.keys.sorted())")
    }

    @Test func cannotSetValuesOutsideTheirRange() throws {
        let imported = try crafted([
            "selfTimerSeconds": 500,
            "historyLimit": -1,
            "jpegQuality": 7.5,
            "historyRetentionDays": 12,
            "recordingFPS": 100_000,
            "imageFormat": "bmp",
            "suppressedWarnings": ["moveToTrash", "eraseDisk"],
            "recordingCameraAnchor": [0.5, 9.0],
            "filenameTemplate": String(repeating: "a", count: 5000),
            "gifMaxWidth": 20.5,
        ])
        #expect(imported.isEmpty, "\(imported.keys.sorted())")
    }

    @Test func goodValuesOfEveryKindComeIn() throws {
        let imported = try crafted([
            "selfTimerSeconds": 5, "jpegQuality": 0.8, "historyRetentionDays": 30, "imageFormat": "heic",
            "suppressedWarnings": ["moveToTrash"], "recordingCameraAnchor": [0.25, 1.0], "filenameTemplate": "Shot {#}",
            "beautifyPresets": Data(#"{"presets":[]}"#.utf8), "recentAnnotationColors": Data("[]".utf8),
        ])
        #expect(imported.count == 9, "control: the same keys with fitting values all come in; got \(imported.keys.sorted())")
    }
}
