import Foundation
import Synchronization
import Testing
import Utilities

struct AutomationLinkTests {
    /// Records every file-system call a check makes.
    final class Recorder: Sendable {
        let calls = Mutex<[String]>([])

        var fileSystem: AutomationFile.FileSystem {
            AutomationFile.FileSystem(
                resolve: { url in self.calls.withLock { $0.append("resolve \(url.path)") }; return url },
                regularFile: { url in self.calls.withLock { $0.append("stat \(url.path)") }; return (true, 10) }
            )
        }
    }

    @Test func automationOffReadsNothing() {
        let recorder = Recorder()
        for route in ["pin", "quick-access", "annotate", "capture-text"] {
            let decision = AutomationLink.evaluate(route: route, allowed: false) {
                AutomationFile.validate("/Volumes/Data/someone/secret.png", kind: .image, fileSystem: recorder.fileSystem)
            }
            guard case .blocked = decision else {
                Issue.record("\(route) wasn't blocked")
                continue
            }
        }
        #expect(recorder.calls.withLock { $0 }.isEmpty, "file checks ran with automation off: \(recorder.calls.withLock { $0 })")
    }

    @Test func automationOnChecksTheFile() {
        let recorder = Recorder()
        let decision = AutomationLink.evaluate(route: "pin", allowed: true) {
            AutomationFile.validate("/tmp/a.png", kind: .image, fileSystem: recorder.fileSystem)
        }
        guard case .resolved(.success(let url)) = decision else {
            Issue.record("expected a file, got \(decision)")
            return
        }
        #expect(url.path == "/tmp/a.png")
        #expect(recorder.calls.withLock { $0 }.count == 2, "control: with automation on the same link reaches the file system")
    }

    @Test func otherRoutesPassThrough() {
        var ran = false
        guard case .notAutomation = AutomationLink.evaluate(route: "open-history", allowed: false, resolve: { ran = true }) else {
            Issue.record("open-history treated as automation")
            return
        }
        #expect(!ran)
    }

    @Test func fileChecks() {
        let symlinked = AutomationFile.FileSystem(resolve: { _ in URL(fileURLWithPath: "/etc/passwd") }, regularFile: { _ in (true, 10) })
        let directory = AutomationFile.FileSystem(resolve: { $0 }, regularFile: { _ in (false, 0) })
        let huge = AutomationFile.FileSystem(resolve: { $0 }, regularFile: { _ in (true, 1 << 40) })
        let nothing = AutomationFile.FileSystem(resolve: { $0 }, regularFile: { _ in nil })
        let fine = AutomationFile.FileSystem(resolve: { $0 }, regularFile: { _ in (true, 100) })
        #expect(AutomationFile.validate("https://example.com/a.png", kind: .image, fileSystem: fine) == .failure(.notLocal))
        #expect(AutomationFile.validate("file://evil.example/a.png", kind: .image, fileSystem: fine) == .failure(.notLocal))
        #expect(AutomationFile.validate("relative/a.png", kind: .image, fileSystem: fine) == .failure(.notLocal))
        #expect(AutomationFile.validate("/tmp/link.png", kind: .image, fileSystem: symlinked) == .failure(.wrongType))
        #expect(AutomationFile.validate("/tmp/folder.png", kind: .image, fileSystem: directory) == .failure(.notAFile))
        #expect(AutomationFile.validate("/tmp/a.png", kind: .image, fileSystem: huge) == .failure(.tooLarge))
        #expect(AutomationFile.validate("/tmp/a.png", kind: .image, fileSystem: nothing) == .failure(.missing))
        #expect(AutomationFile.validate("/tmp/a.mov", kind: .image, fileSystem: fine) == .failure(.wrongType))
        #expect(AutomationFile.validate("/tmp/a.mov", kind: .imageOrMovie, fileSystem: fine) == .success(URL(fileURLWithPath: "/tmp/a.mov")))
        #expect(AutomationFile.validate("file:///tmp/a.png", kind: .image, fileSystem: fine) == .success(URL(fileURLWithPath: "/tmp/a.png")))
    }

    @Test func realSymlinkIsResolved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("notes.txt")
        try Data("x".utf8).write(to: target)
        let link = folder.appendingPathComponent("innocent.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(AutomationFile.validate(link.path, kind: .image) == .failure(.wrongType))
        let picture = folder.appendingPathComponent("real.png")
        try Data([0x89]).write(to: picture)
        #expect(AutomationFile.validate(picture.path, kind: .image).map(\.lastPathComponent) == .success("real.png"), "control: a real png passes")
    }
}
