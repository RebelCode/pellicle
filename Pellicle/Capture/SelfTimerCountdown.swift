import AppKit

enum SelfTimerCountdown {
    /// Counts down over the area, then gives the window server a moment to take the dial away. False when cancelled.
    static func run(around rect: CGRect, seconds: Int) async -> Bool {
        guard seconds > 0 else { return true }
        let window = CountdownWindow(globalRect: rect, kind: .screenshot)
        var cancelled = false
        var skipped = false
        window.onCancel = { cancelled = true }
        window.onSkip = { skipped = true }
        let start = ContinuousClock.now
        for (index, number) in stride(from: seconds, through: 1, by: -1).enumerated() {
            window.show(number, of: seconds)
            let tick = start + .seconds(index + 1)
            while !cancelled, !skipped, ContinuousClock.now < tick {
                try? await Task.sleep(for: .milliseconds(25))
            }
            if cancelled || skipped { break }
        }
        window.orderOut(nil)
        guard !cancelled else { return false }
        try? await Task.sleep(for: .milliseconds(150))
        return true
    }
}
