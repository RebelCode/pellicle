import Foundation

public struct HistoryRecord: Codable, Identifiable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case image
        case video
    }

    public var id: UUID
    public var createdAt: Date
    public var kind: Kind
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var scale: Double
    public var duration: Double?
    public var fileName: String
    public var thumbnailName: String
    /// Text recognised in a screenshot, used by search. Nil until History has read it; empty when there is none.
    public var text: String?
    /// When the annotations saved with a screenshot last changed; nil when it has none.
    public var editedAt: Date?

    public init(
        id: UUID, createdAt: Date, kind: Kind, pixelWidth: Int, pixelHeight: Int, scale: Double,
        duration: Double? = nil, fileName: String, thumbnailName: String, text: String? = nil, editedAt: Date? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.kind = kind
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.scale = scale
        self.duration = duration
        self.fileName = fileName
        self.thumbnailName = thumbnailName
        self.text = text
        self.editedAt = editedAt
    }

    /// True when the file names are the ones History writes, "<id>.<ext>" and "<id>-thumb.png", so a
    /// hand-edited record can't point outside the History folder.
    public var hasExpectedFileNames: Bool {
        let base = id.uuidString
        guard thumbnailName == "\(base)-thumb.png", fileName.hasPrefix("\(base).") else { return false }
        let fileExtension = fileName.dropFirst(base.count + 1)
        return (1...8).contains(fileExtension.count) && fileExtension.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    public var isGIF: Bool { fileName.lowercased().hasSuffix(".gif") }

    public var pointWidth: Int { Int((Double(pixelWidth) / max(scale, 1)).rounded()) }
    public var pointHeight: Int { Int((Double(pixelHeight) / max(scale, 1)).rounded()) }
}

public enum HistoryPolicy {
    /// Ids of the oldest records beyond the limit. A limit of 0 or less means history is off and prunes nothing.
    public static func idsToPrune(_ records: [HistoryRecord], limit: Int) -> [UUID] {
        guard limit > 0, records.count > limit else { return [] }
        let newestFirst = records.sorted { $0.createdAt > $1.createdAt }
        return newestFirst.dropFirst(limit).map(\.id)
    }

    /// The next screenshot whose text hasn't been read, or nil when every one has or text search is off.
    public static func nextToIndex(_ records: [HistoryRecord], textSearch: Bool) -> HistoryRecord? {
        guard textSearch else { return nil }
        return records.first { $0.kind == .image && $0.text == nil }
    }
}
