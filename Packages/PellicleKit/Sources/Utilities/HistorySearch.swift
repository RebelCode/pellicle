import Foundation

public enum HistoryFilter: String, CaseIterable, Sendable {
    case all
    case screenshots
    case recordings
    case gifs

    public func includes(_ record: HistoryRecord) -> Bool {
        switch self {
        case .all: true
        case .screenshots: record.kind == .image
        case .recordings: record.kind == .video && !record.isGIF
        case .gifs: record.isGIF
        }
    }
}

public enum HistorySearch {
    /// True when every word of the query appears in the record's recognised text, its kind, its size or one of
    /// the date strings the caller passes, ignoring case and accents. An empty query matches everything.
    public static func matches(_ record: HistoryRecord, query: String, dateTexts: [String] = []) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return true }
        let haystack = searchableText(of: record, dateTexts: dateTexts)
        return words.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    static func searchableText(of record: HistoryRecord, dateTexts: [String]) -> String {
        let kind: String
        switch record.kind {
        case .image: kind = record.editedAt == nil ? "screenshot image" : "screenshot image annotated edited"
        case .video: kind = record.isGIF ? "gif animation recording" : "recording video movie"
        }
        let size = [(record.pixelWidth, record.pixelHeight), (record.pointWidth, record.pointHeight)]
            .map { "\($0.0)x\($0.1) \($0.0)\u{00D7}\($0.1)" }.joined(separator: " ")
        return ([kind, size, record.text ?? ""] + dateTexts).joined(separator: "\n")
    }
}

public struct HistoryDay: Sendable, Equatable {
    public let start: Date
    public let records: [HistoryRecord]
}

public enum HistoryDays {
    /// Groups records by calendar day, keeping their order. Records are expected newest first.
    public static func group(_ records: [HistoryRecord], calendar: Calendar = .current) -> [HistoryDay] {
        var days: [HistoryDay] = []
        var current: (start: Date, records: [HistoryRecord])?
        for record in records {
            let start = calendar.startOfDay(for: record.createdAt)
            if let open = current, open.start == start {
                current?.records.append(record)
            } else {
                if let open = current { days.append(HistoryDay(start: open.start, records: open.records)) }
                current = (start, [record])
            }
        }
        if let open = current { days.append(HistoryDay(start: open.start, records: open.records)) }
        return days
    }
}
