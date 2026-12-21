import CoreGraphics
import Foundation

/// An area handed to a pellicle:// link as x, y, width and height in points from the bottom-left corner of a
/// display, and optionally display, where 1 is the main display.
public struct AutomationArea: Equatable, Sendable {
    public var rect: CGRect
    public var display: Int?

    public enum Failure: Error, Equatable {
        case incomplete
        case notANumber(String)
        case empty
        case noSuchDisplay(Int)
    }

    public init(rect: CGRect, display: Int? = nil) {
        self.rect = rect
        self.display = display
    }

    /// nil when the link gives no area. width and height may also be written w and h.
    public static func parse(_ value: (String) -> String?) throws -> AutomationArea? {
        let names = [("x", "x"), ("y", "y"), ("width", "w"), ("height", "h")]
        let raw = names.map { value($0.0) ?? value($0.1) }
        let display = try value("display").map { text -> Int in
            guard let number = Int(text) else { throw Failure.notANumber("display") }
            return number
        }
        if raw.allSatisfy({ $0 == nil }) {
            return nil
        }
        guard raw.allSatisfy({ $0 != nil }) else { throw Failure.incomplete }
        var numbers: [Double] = []
        for (text, name) in zip(raw, names) {
            guard let number = Double(text!), number.isFinite else { throw Failure.notANumber(name.0) }
            numbers.append(number)
        }
        guard numbers[2] >= 1, numbers[3] >= 1 else { throw Failure.empty }
        return AutomationArea(rect: CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]), display: display)
    }

    /// The 0-based index into the screen list for display, nil when the link didn't name one.
    public static func displayIndex(_ display: Int?, count: Int) throws -> Int? {
        guard let display else { return nil }
        guard (1...max(count, 1)).contains(display), count > 0 else { throw Failure.noSuchDisplay(display) }
        return display - 1
    }

    /// The area on a display whose frame is in AppKit coordinates (bottom-left origin), clipped to that display.
    /// Nil when nothing of it is on the display.
    public func appKitRect(onDisplayAt frame: CGRect) -> CGRect? {
        let placed = rect.offsetBy(dx: frame.minX, dy: frame.minY).intersection(frame)
        guard !placed.isNull, placed.width >= 1, placed.height >= 1 else { return nil }
        return placed
    }
}

/// The yes-or-no values a pellicle:// link may carry: 1, true and yes are on; 0, false and no are off.
public enum AutomationFlag {
    public static func parse(_ text: String?) -> Bool? {
        switch text?.lowercased() {
        case "1", "true", "yes": true
        case "0", "false", "no": false
        default: nil
        }
    }
}
