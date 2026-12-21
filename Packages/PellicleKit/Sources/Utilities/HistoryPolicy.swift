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
    /// The file this entry was opened from, for a file opened in Pellicle rather than captured; nil for captures.
    public var sourcePath: String?
    /// That file's modification date when it was opened, so opening it again unchanged finds this entry.
    public var sourceModifiedAt: Date?
    /// Where else this recording was delivered, such as the save folder and the copy Quick Access shows, so the
    /// editor opening one of them finds the edit data History keeps beside its own copy.
    public var copies: [String]?
    /// The link from the last time this capture was uploaded.
    public var upload: HistoryUpload?

    public init(
        id: UUID, createdAt: Date, kind: Kind, pixelWidth: Int, pixelHeight: Int, scale: Double,
        duration: Double? = nil, fileName: String, thumbnailName: String, text: String? = nil, editedAt: Date? = nil,
        sourcePath: String? = nil, sourceModifiedAt: Date? = nil, copies: [String]? = nil, upload: HistoryUpload? = nil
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
        self.sourcePath = sourcePath
        self.sourceModifiedAt = sourceModifiedAt
        self.copies = copies
        self.upload = upload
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

/// Where a capture was uploaded, and until when a presigned link works.
public struct HistoryUpload: Codable, Sendable, Equatable {
    public var link: String
    public var uploadedAt: Date
    /// Nil for a public link, which doesn't expire.
    public var expiresAt: Date?

    public init(link: String, uploadedAt: Date, expiresAt: Date? = nil) {
        self.link = link
        self.uploadedAt = uploadedAt
        self.expiresAt = expiresAt
    }

    /// The link, while it still works.
    public func link(at date: Date = Date()) -> URL? {
        guard expiresAt.map({ $0 > date }) ?? true, let url = URL(string: link), ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }
}

/// How long History keeps a capture, as a Settings choice.
public enum HistoryRetention: Int, CaseIterable, Sendable {
    case forever = 0
    case oneDay = 1
    case threeDays = 3
    case oneWeek = 7
    case twoWeeks = 14
    case oneMonth = 30

    public var maxAge: TimeInterval? {
        self == .forever ? nil : TimeInterval(rawValue) * 24 * 3600
    }

    public var title: String {
        switch self {
        case .forever: "Never"
        case .oneDay: "After 1 day"
        case .threeDays: "After 3 days"
        case .oneWeek: "After 1 week"
        case .twoWeeks: "After 2 weeks"
        case .oneMonth: "After 1 month"
        }
    }

    /// The choice for a stored number of days; anything unexpected keeps captures for good.
    public init(days: Int) {
        self = Self(rawValue: days) ?? .forever
    }
}

public enum HistoryPolicy {
    /// Ids of the oldest records beyond the limit. A limit of 0 or less means history is off and prunes nothing.
    public static func idsToPrune(_ records: [HistoryRecord], limit: Int) -> [UUID] {
        guard limit > 0, records.count > limit else { return [] }
        let newestFirst = records.sorted { $0.createdAt > $1.createdAt }
        return newestFirst.dropFirst(limit).map(\.id)
    }

    /// Ids of the records beyond the count limit and of those older than maxAge. A limit of 0 or less keeps any
    /// number; a maxAge of nil or 0 or less keeps them for good.
    public static func idsToPrune(_ records: [HistoryRecord], limit: Int, maxAge: TimeInterval?, now: Date = Date()) -> [UUID] {
        var doomed = idsToPrune(records, limit: limit)
        if let maxAge, maxAge > 0 {
            let cutoff = now.addingTimeInterval(-maxAge)
            let known = Set(doomed)
            doomed += records.filter { $0.createdAt < cutoff && !known.contains($0.id) }.map(\.id)
        }
        return doomed
    }

    /// The entry made the last time this file was opened, when the file hasn't changed since.
    public static func record(openedFrom path: String, modifiedAt: Date?, in records: [HistoryRecord]) -> HistoryRecord? {
        records.filter { $0.sourcePath == path }.max { $0.createdAt < $1.createdAt }.flatMap { record in
            guard let modifiedAt, let opened = record.sourceModifiedAt else { return nil }
            return abs(opened.timeIntervalSince(modifiedAt)) < 1 ? record : nil
        }
    }

    /// The newest recording delivered to path whose History copy is still the same size as the file there, so a file
    /// replaced or edited since doesn't pick up another recording's edit data.
    public static func record(forCopy path: String, fileSize: Int?, in records: [HistoryRecord], historySize: (HistoryRecord) -> Int?) -> HistoryRecord? {
        guard let fileSize else { return nil }
        return records.filter { $0.kind == .video && ($0.copies ?? []).contains(path) }
            .sorted { $0.createdAt > $1.createdAt }
            .first { historySize($0) == fileSize }
    }

    /// The next screenshot whose text hasn't been read, or nil when every one has or text search is off.
    public static func nextToIndex(_ records: [HistoryRecord], textSearch: Bool) -> HistoryRecord? {
        guard textSearch else { return nil }
        return records.first { $0.kind == .image && $0.text == nil }
    }
}
