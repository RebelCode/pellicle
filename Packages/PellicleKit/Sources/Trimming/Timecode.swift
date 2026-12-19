import Foundation

public enum Timecode {
    /// "0:07.40", or "1:02:07.40" past an hour. Hundredths are cut, not rounded, so the readout never runs ahead of the frame.
    public static func string(_ seconds: Double, fractionDigits: Int = 2) -> String {
        let seconds = seconds.isFinite ? max(0, seconds) : 0
        let digits = min(max(fractionDigits, 0), 3)
        let unit = pow(10, Double(digits))
        let ticks = Int((seconds * unit + 1e-6).rounded(.down))
        let whole = ticks / Int(unit)
        let fraction = ticks % Int(unit)
        let hours = whole / 3600
        let minutes = whole / 60 % 60
        let secs = whole % 60
        var text = hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
        if digits > 0 {
            text += "." + String(format: "%0\(digits)d", fraction)
        }
        return text
    }

    /// A length at a glance: whole seconds rounded to the nearest ("0:08" for 7.98 s), tenths under one second.
    public static func duration(_ seconds: Double) -> String {
        let seconds = seconds.isFinite ? max(0, seconds) : 0
        if seconds > 0 && seconds < 0.95 { return string(seconds, fractionDigits: 1) }
        return string(seconds.rounded(), fractionDigits: 0)
    }
}
