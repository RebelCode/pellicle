import Annotation
import AppKit
import OSLog
import UniformTypeIdentifiers
import Utilities

/// Export and import of every setting, shortcut and preset, with the pictures presets use, as one file.
enum SettingsTransfer {
    static var contentType: UTType {
        UTType(filenameExtension: SettingsBackup.fileExtension, conformingTo: .propertyList) ?? .propertyList
    }

    /// Asks where to save the backup, then writes it.
    static func export() {
        NSApp.activate()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [contentType]
        panel.nameFieldStringValue = "Pellicle Settings \(Date().formatted(.iso8601.year().month().day())).\(SettingsBackup.fileExtension)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try backupData().write(to: url, options: .atomic)
            HUD.show("Settings exported", symbol: "checkmark.circle")
        } catch {
            Logger.pellicle.error("Settings export failed: \(error.localizedDescription, privacy: .public)")
            HUD.show("Couldn\u{2019}t export the settings", symbol: "exclamationmark.triangle")
        }
    }

    /// Asks for a backup, confirms, applies it and restarts so every part of Pellicle picks it up.
    static func importBackup() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [contentType, .propertyList]
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let contents: SettingsBackup.Contents
        do {
            contents = try SettingsBackup.decode(Data(contentsOf: url))
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn\u{2019}t import \u{201C}\(url.lastPathComponent)\u{201D}"
            alert.informativeText = (error as? LocalizedError)?.errorDescription ?? "The file couldn\u{2019}t be read."
            alert.runModal()
            return
        }
        let alert = NSAlert()
        alert.messageText = "Replace your settings with this backup?"
        alert.informativeText = "Settings, shortcuts and beautify presets change to the ones in \u{201C}\(url.lastPathComponent)\u{201D}"
            + (contents.exportedAt.map { ", saved \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "")
            + ". History and saved files aren\u{2019}t touched. Pellicle restarts to finish."
        alert.addButton(withTitle: "Import and Restart")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        apply(contents)
        Permissions.relaunch()
    }

    /// Everything a backup holds, as the file's bytes.
    static func backupData() throws -> Data {
        let pictures = (try? FileManager.default.contentsOfDirectory(at: BeautifyImages.directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        var data: [String: Data] = [:]
        for url in pictures.prefix(SettingsBackup.maxPictures) where SettingsBackup.isSafePictureName(url.lastPathComponent) {
            data[url.lastPathComponent] = try? Data(contentsOf: url, options: .mappedIfSafe)
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return try SettingsBackup.encode(.init(preferences: currentPreferences(), pictures: data, appVersion: version, exportedAt: Date()))
    }

    /// Pellicle's own preferences as stored, without the system-wide and launch-argument values UserDefaults mixes in.
    static func currentPreferences() -> [String: Any] {
        let defaults = SettingsStore.shared.storage
        let global = Set((UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain) ?? [:]).keys)
        let arguments = Set(UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain).keys)
        return SettingsBackup.portable(defaults.dictionaryRepresentation().filter { !global.contains($0.key) && !arguments.contains($0.key) })
    }

    /// Writes the backup over the current settings: portable settings missing from it go back to their defaults,
    /// pictures land in the backgrounds folder and presets are pointed at them. Takes effect after a restart.
    @discardableResult
    static func apply(_ contents: SettingsBackup.Contents) -> (settings: Int, pictures: Int) {
        let defaults = SettingsStore.shared.storage
        for key in currentPreferences().keys where contents.preferences[key] == nil {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in contents.preferences {
            defaults.set(value, forKey: key)
        }
        let folder = BeautifyImages.directory
        var written = 0
        if !contents.pictures.isEmpty {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, data) in contents.pictures {
                let destination = folder.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: destination.path) || (try? data.write(to: destination, options: .atomic)) != nil {
                    written += 1
                }
            }
        }
        if let presets = defaults.data(forKey: "beautifyPresets"),
           let library = try? JSONDecoder().decode(BeautifyPresetLibrary.self, from: presets),
           let moved = try? JSONEncoder().encode(library.relocatingPictures(to: folder)) {
            defaults.set(moved, forKey: "beautifyPresets")
        }
        Logger.pellicle.info("Imported \(contents.preferences.count) settings and \(written) pictures")
        return (contents.preferences.count, written)
    }
}
