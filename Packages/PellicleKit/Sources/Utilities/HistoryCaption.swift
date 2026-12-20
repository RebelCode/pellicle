import Foundation

/// The detail line under a History tile and under a recent capture in the menu. Screenshots show their size in
/// pixels; recordings and GIFs show their kind and length, and leave the size to the tooltip.
public enum HistoryCaption {
    public static func detail(for record: HistoryRecord) -> String {
        switch record.kind {
        case .image:
            let size = size(of: record)
            return record.editedAt == nil ? size : "Annotated \u{00B7} \(size)"
        case .video:
            return "\(record.isGIF ? "GIF" : "Recording") \u{00B7} \(duration(record.duration ?? 0))"
        }
    }

    /// The record's name in the Recent Captures menu: "Screenshot", "Annotated Screenshot", "Recording" or "GIF".
    public static func kind(of record: HistoryRecord) -> String {
        switch record.kind {
        case .image: record.editedAt == nil ? "Screenshot" : "Annotated Screenshot"
        case .video: record.isGIF ? "GIF" : "Recording"
        }
    }

    /// The line under the name in the Recent Captures menu. Screenshots add their size; a recording's length sits
    /// on its preview, and its stored size is the poster frame's, so it shows its age alone.
    public static func menuDetail(for record: HistoryRecord, now: Date, calendar: Calendar = .current) -> String {
        let age = age(of: record.createdAt, now: now, calendar: calendar)
        return record.kind == .image ? "\(age) \u{00B7} \(size(of: record))" : age
    }

    /// "Just now", "5 min ago", "3 hr ago", "Yesterday", "4 days ago", then the date: "Dec 12", with the year when it isn't this one.
    public static func age(of date: Date, now: Date, calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "Just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if calendar.isDate(date, inSameDayAs: now) { return "\(Int(seconds / 3600)) hr ago" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 1 { return "Yesterday" }
        if days < 7 { return "\(days) days ago" }
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) { style = style.year() }
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style.locale(calendar.locale ?? .current))
    }

    public static func size(of record: HistoryRecord) -> String {
        Dimensions.pixels(record.pixelWidth, record.pixelHeight)
    }

    /// A clock time with two-digit hours, "00:45" or "12:45 AM", so it can't be read as a duration like "0:12".
    public static let clockTime = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits)

    /// "0:12", or "1:02:09" from an hour up.
    public static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = total % 3600 / 60
        let rest = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }
}
