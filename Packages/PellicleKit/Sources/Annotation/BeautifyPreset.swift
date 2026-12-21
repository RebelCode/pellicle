import Foundation

public struct BeautifyPreset: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var style: BeautifyStyle

    public init(id: UUID = UUID(), name: String, style: BeautifyStyle) {
        self.id = id
        self.name = name
        self.style = style
    }
}

/// Saved beautify styles and which one is the default.
public struct BeautifyPresetLibrary: Codable, Sendable, Equatable {
    public private(set) var presets: [BeautifyPreset]
    public private(set) var defaultID: UUID?

    public init(presets: [BeautifyPreset] = [], defaultID: UUID? = nil) {
        self.presets = presets
        self.defaultID = defaultID.flatMap { id in presets.contains { $0.id == id } ? id : nil }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            presets: try container.decode([BeautifyPreset].self, forKey: .presets),
            defaultID: try container.decodeIfPresent(UUID.self, forKey: .defaultID)
        )
    }

    /// The library with every picture background pointing into `directory` under the same file name, for presets
    /// brought over from a backup made where that folder sat somewhere else.
    public func relocatingPictures(to directory: URL) -> BeautifyPresetLibrary {
        let moved = presets.map { preset -> BeautifyPreset in
            guard case .image(let url) = preset.style.background else { return preset }
            var preset = preset
            preset.style.background = .image(directory.appendingPathComponent(url.lastPathComponent))
            return preset
        }
        return BeautifyPresetLibrary(presets: moved, defaultID: defaultID)
    }

    public var defaultPreset: BeautifyPreset? {
        presets.first { $0.id == defaultID }
    }

    public func preset(withID id: UUID) -> BeautifyPreset? {
        presets.first { $0.id == id }
    }

    /// The preset whose style is this one, whether or not the style is switched on.
    public func preset(matching style: BeautifyStyle) -> BeautifyPreset? {
        var enabled = style
        enabled.enabled = true
        return presets.first { $0.style == enabled }
    }

    /// Saves the style under a new name; the first preset becomes the default.
    @discardableResult
    public mutating func save(_ style: BeautifyStyle, named name: String? = nil) -> BeautifyPreset {
        var style = style
        style.enabled = true
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let preset = BeautifyPreset(name: uniqueName(trimmed.isEmpty ? "Preset" : trimmed, numbered: trimmed.isEmpty), style: style)
        presets.append(preset)
        if defaultID == nil { defaultID = preset.id }
        return preset
    }

    /// Blank names are ignored; a name another preset has gets a number.
    public mutating func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = presets.firstIndex(where: { $0.id == id }), presets[index].name != trimmed else { return }
        presets[index].name = uniqueName(trimmed, numbered: false, excluding: id)
    }

    public mutating func update(_ id: UUID, to style: BeautifyStyle) {
        guard let index = presets.firstIndex(where: { $0.id == id }) else { return }
        var style = style
        style.enabled = true
        presets[index].style = style
    }

    public mutating func delete(_ id: UUID) {
        presets.removeAll { $0.id == id }
        if defaultID == id { defaultID = nil }
    }

    public mutating func setDefault(_ id: UUID?) {
        defaultID = id.flatMap { id in presets.contains { $0.id == id } ? id : nil }
    }

    private func uniqueName(_ base: String, numbered: Bool, excluding id: UUID? = nil) -> String {
        let taken = Set(presets.filter { $0.id != id }.map { $0.name.lowercased() })
        if !numbered && !taken.contains(base.lowercased()) { return base }
        var number = numbered ? 1 : 2
        while taken.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }

    /// What a new install starts with.
    public static var starter: BeautifyPresetLibrary {
        var library = BeautifyPresetLibrary()
        library.save(BeautifyStyle(padding: 72, background: .wallpaper("dawn"), cornerRadius: 12, shadow: true), named: "Dawn")
        library.save(BeautifyStyle(padding: 48, background: .balanced, cornerRadius: 10, shadow: true), named: "Seamless")
        return library
    }
}
