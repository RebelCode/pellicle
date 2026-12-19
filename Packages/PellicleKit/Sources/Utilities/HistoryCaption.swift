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
