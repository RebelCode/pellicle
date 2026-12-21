import CoreGraphics

/// Finds the window that draws the desktop picture on a display, so the desktop can be covered with an exact copy of it.
public enum WallpaperWindow {
    public struct Candidate: Equatable, Sendable {
        public var id: UInt32
        public var layer: Int
        /// Global points, the same space as the display frame.
        public var frame: CGRect
        public var isOnScreen: Bool

        public init(id: UInt32, layer: Int, frame: CGRect, isOnScreen: Bool = true) {
            self.id = id
            self.layer = layer
            self.frame = frame
            self.isOnScreen = isOnScreen
        }
    }

    /// The topmost on-screen window under the desktop icons that covers the whole display. The system's backstop
    /// sits under the picture at a lower level, and the icons and widgets sit at or above iconLayer.
    public static func pick(_ candidates: [Candidate], displayFrame: CGRect, iconLayer: Int) -> UInt32? {
        candidates
            .filter { $0.isOnScreen && $0.layer < iconLayer && covers($0.frame, displayFrame) }
            .max { $0.layer < $1.layer }?.id
    }

    private static func covers(_ frame: CGRect, _ display: CGRect) -> Bool {
        abs(frame.minX - display.minX) <= 1 && abs(frame.minY - display.minY) <= 1
            && frame.width >= display.width - 1 && frame.height >= display.height - 1
    }
}
