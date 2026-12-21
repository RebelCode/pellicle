import Foundation
import Testing
import Utilities

struct UploadSettingsTests {
    @Test func uploadSettingsNeverTravel() throws {
        let attack: [String: Any] = [
            "uploadEndpoint": "https://attacker.example.com", "uploadBucket": "theirs", "uploadAccessKeyID": "AKID",
            "afterCaptureUpload": true, "afterRecordingUpload": true, "uploadPublicURL": "https://attacker.example.com",
            "selfTimerSeconds": 3,
        ]
        let data = try SettingsBackup.encode(SettingsBackup.Contents(preferences: attack))
        let back = try SettingsBackup.decode(data)
        #expect(Set(back.preferences.keys) == ["selfTimerSeconds"])
        for key in SettingsBackup.leftOut {
            #expect(SettingsBackup.Schema.pellicle.rules[key] == nil, "\(key) is left out but also listed")
        }
    }

    @Test func uploadIsAnAfterCaptureChoice() {
        let plan = AfterCapturePlan(screenshot: AfterCaptureChoices(upload: true), recording: AfterCaptureChoices(), isVideo: false)
        #expect(plan.upload && !plan.copy)
        #expect(AfterCapturePlan(screenshot: AfterCaptureChoices(), recording: AfterCaptureChoices(upload: true), isVideo: true).upload)
        #expect(AfterCapturePlan(screenshot: AfterCaptureChoices(upload: true), recording: AfterCaptureChoices(), override: .copy, isVideo: false) == AfterCapturePlan(copy: true))
        #expect(AfterCapturePlan(screenshot: AfterCaptureChoices(), recording: AfterCaptureChoices(), override: .upload, isVideo: true) == AfterCapturePlan(upload: true))
        #expect(!AfterCaptureChoices(upload: true).keepsNothing)
    }

    @Test func historyRemembersTheLinkAndOldRecordsStillRead() throws {
        let old = Data(#"{"id":"6F1A0E3C-6D3B-4F57-9A1E-1D7B0F2C3A4B","createdAt":"2026-01-01T00:00:00Z","kind":"image","pixelWidth":10,"pixelHeight":10,"scale":2,"fileName":"6F1A0E3C-6D3B-4F57-9A1E-1D7B0F2C3A4B.png","thumbnailName":"6F1A0E3C-6D3B-4F57-9A1E-1D7B0F2C3A4B-thumb.png"}"#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var record = try decoder.decode(HistoryRecord.self, from: old)
        #expect(record.upload == nil)
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        record.upload = HistoryUpload(link: "https://cdn.example.com/a.png", uploadedAt: now, expiresAt: now.addingTimeInterval(60))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let again = try decoder.decode(HistoryRecord.self, from: encoder.encode(record))
        #expect(again.upload?.link(at: now)?.absoluteString == "https://cdn.example.com/a.png")
        #expect(again.upload?.link(at: now.addingTimeInterval(61)) == nil)
        #expect(HistoryUpload(link: "javascript:alert(1)", uploadedAt: now).link(at: now) == nil)
    }
}
