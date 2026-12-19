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

public enum PinBar {
    /// How far the hover bar may reach past either side of the pin, in total.
    public static let overhang: CGFloat = 40

    /// How many optional controls fit, taking them in order, so a bar of fixedWidth plus those controls
    /// is no wider than the pin plus the overhang. List the control to keep longest first.
    public static func fittingCount(fixedWidth: CGFloat, optionalWidths: [CGFloat], pinWidth: CGFloat) -> Int {
        var width = fixedWidth
        var count = 0
        for optional in optionalWidths {
            width += optional
            guard width <= pinWidth + overhang else { break }
            count += 1
        }
        return count
    }
}

public enum PinOpacity {
    public static let range: ClosedRange<Double> = 0.2...1

    /// Moves opacity by a signed amount and snaps to whole percents.
    public static func adjusted(_ opacity: Double, by amount: Double) -> Double {
        (min(max(opacity + amount, range.lowerBound), range.upperBound) * 100).rounded() / 100
    }

    public static func label(for opacity: Double) -> String {
        "Opacity \(Int((opacity * 100).rounded()))%"
    }
}
