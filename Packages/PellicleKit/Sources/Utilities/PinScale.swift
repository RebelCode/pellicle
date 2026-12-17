import Foundation

public enum PinScale {
    public static let range: ClosedRange<Double> = 0.1...8

    public static func clamped(_ scale: Double) -> Double {
        min(max(scale, range.lowerBound), range.upperBound)
    }

    /// Scales by a signed amount, where 0.1 grows the pin by ten percent.
    public static func adjusted(_ scale: Double, by amount: Double) -> Double {
        clamped(scale * max(0.05, 1 + amount))
    }

    public static func label(for scale: Double) -> String {
        "\(Int((scale * 100).rounded()))%"
    }
}
