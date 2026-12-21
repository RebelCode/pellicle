import AppKit
import KeyboardShortcuts
import Recording

/// The bar under the area while recording: time, pause, restart, discard, what's being heard, and stop.
/// A microphone that hears nothing turns its indicator orange and says so, until sound comes through.
/// Restart and discard throw work away, so each asks for a second click within a few seconds.
final class RecordingControlsPanel: RecordingBarPanel {
    var onPause: (() -> Void)?
    var onResume: (() -> Void)?
    var onRestart: (() -> Void)?
    var onDiscard: (() -> Void)?
    var onStop: (() -> Void)?

    private let dot = NSView()
    private let time = NSTextField(labelWithString: "0:00")
    private let pause = BarButton(symbol: "pause.fill", help: "Pause")
    private let restart = BarButton(symbol: "arrow.counterclockwise", help: "Restart")
    private let discard = BarButton(symbol: "trash", help: "Discard")
    private let microphone = NSImageView()
    private let meter = LevelMeter()
    private let silentLabel = NSTextField(labelWithString: "No sound")
    private var microphoneGroup: NSStackView?
    private var microphoneName: String?
    private(set) var isMicrophoneSilent = false
    private let systemAudio = NSImageView()
    private let stop = BarPrimaryButton(title: nil, symbol: "stop.fill", fill: .systemRed, help: "Stop and save")
    private var timeWidth: NSLayoutConstraint?
    private var armed: BarButton?
    private var disarmTask: Task<Void, Never>?
    private var isPaused = false

    init(area: CGRect, microphone microphoneName: String?, systemAudio hasSystemAudio: Bool) {
        super.init()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.translatesAutoresizingMaskIntoConstraints = false
        time.font = Design.TextStyle(size: Design.Typography.emphasis.size, weight: .semibold, monospacedDigits: true).nsFont
        time.textColor = .labelColor
        time.alignment = .left
        time.translatesAutoresizingMaskIntoConstraints = false
        let status = NSStackView(views: [dot, time])
        status.spacing = Design.Space.sm
        status.edgeInsets = NSEdgeInsets(top: 0, left: Design.Space.md - Design.Bar.inset, bottom: 0, right: 0)
        status.setAccessibilityElement(true)
        status.setAccessibilityRole(.staticText)
        NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 8), dot.heightAnchor.constraint(equalToConstant: 8)])
        timeWidth = time.widthAnchor.constraint(equalToConstant: 36)
        timeWidth?.isActive = true

        configureIndicator(microphone, on: microphoneName != nil, onSymbol: "mic.fill", offSymbol: "mic.slash.fill",
                           help: microphoneName.map { "Recording \($0)" } ?? "Microphone off")
        configureIndicator(systemAudio, on: hasSystemAudio, onSymbol: "speaker.wave.2.fill", offSymbol: "speaker.slash.fill",
                           help: hasSystemAudio ? "Recording system audio" : "System audio off")

        for (button, action) in [(pause, #selector(pausePressed)), (restart, #selector(restartPressed)), (discard, #selector(discardPressed))] {
            button.target = self
            button.action = action
        }
        stop.target = self
        stop.action = #selector(stopPressed)

        meter.isHidden = microphoneName == nil
        self.microphoneName = microphoneName
        silentLabel.font = Design.TextStyle(size: Design.Typography.caption.size, weight: .semibold).nsFont
        silentLabel.textColor = .systemOrange
        silentLabel.isHidden = true
        silentLabel.setAccessibilityElement(false)
        let microphoneGroup = NSStackView(views: [microphone, meter, silentLabel])
        microphoneGroup.spacing = 0
        microphoneGroup.setCustomSpacing(Design.Space.xs, after: meter)
        microphoneGroup.setAccessibilityElement(true)
        microphoneGroup.setAccessibilityLabel(microphone.toolTip)
        self.microphoneGroup = microphoneGroup
        for view in [status, Self.separator(), pause, restart, discard, Self.separator(), microphoneGroup, systemAudio, Self.separator()] as [NSView] {
            stack.addArrangedSubview(view)
        }
        stack.addArrangedSubview(stop)
        update(elapsed: 0, paused: false)
        place(near: area)
    }

    private func configureIndicator(_ view: NSImageView, on: Bool, onSymbol: String, offSymbol: String, help: String) {
        view.image = NSImage(systemSymbolName: on ? onSymbol : offSymbol, accessibilityDescription: help)?
            .withSymbolConfiguration(Design.IconButton.Size.small.symbolConfiguration)
        view.contentTintColor = on ? .labelColor : .tertiaryLabelColor
        view.toolTip = help
        view.setAccessibilityLabel(help)
        view.imageScaling = .scaleNone
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: Design.ControlHeight.small),
            view.heightAnchor.constraint(equalToConstant: Design.ControlHeight.regular),
        ])
    }

    func setLevel(_ level: Float) {
        meter.level = level
    }

    /// Shows or clears the warning that the microphone hears nothing.
    func setMicrophoneSilent(_ silent: Bool) {
        guard let microphoneName, silent != isMicrophoneSilent else { return }
        isMicrophoneSilent = silent
        let help = silent ? "No sound from \(microphoneName). Check that it isn't muted." : "Recording \(microphoneName)"
        configureIndicator(microphone, on: true, onSymbol: silent ? "mic.badge.xmark" : "mic.fill", offSymbol: "mic.slash.fill", help: help)
        microphone.contentTintColor = silent ? .systemOrange : .labelColor
        silentLabel.isHidden = !silent
        meter.isHidden = silent
        microphoneGroup?.setAccessibilityLabel(help)
        if silent {
            NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
                .announcement: help, .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
        if isVisible { relayout() }
    }

    func update(elapsed: TimeInterval, paused: Bool) {
        let text = RecordingClock.format(elapsed)
        if time.stringValue != text {
            time.stringValue = text
            let widest = String(text.map { $0.isNumber ? "0" : $0 })
            let width = ceil((widest as NSString).size(withAttributes: [.font: time.font!]).width) + 1
            if timeWidth?.constant != width {
                timeWidth?.constant = width
                if isVisible { relayout() }
            }
        }
        time.superview?.setAccessibilityLabel(paused ? "Paused at \(text)" : "Recording, \(text)")
        guard paused != isPaused || dot.layer?.backgroundColor == nil else { return }
        isPaused = paused
        time.textColor = paused ? .secondaryLabelColor : .labelColor
        pause.symbol = paused ? "play.fill" : "pause.fill"
        let shortcut = KeyboardShortcuts.getShortcut(for: .pauseRecording).map { " (\($0))" } ?? ""
        pause.toolTip = (paused ? "Resume" : "Pause") + shortcut
        pause.setAccessibilityLabel(pause.toolTip)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.layer?.backgroundColor = (paused ? NSColor.systemOrange : NSColor.systemRed).cgColor
        }
        dot.layer?.removeAnimation(forKey: "pulse")
        if !paused && !Motion.reduced {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.3
            pulse.duration = 0.9
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            dot.layer?.add(pulse, forKey: "pulse")
        }
    }

    /// First click shows what will happen; a second click within three seconds does it.
    private func confirm(_ button: BarButton, title: String, tint: NSColor, then action: (() -> Void)?) {
        if armed === button {
            disarm()
            action?()
            return
        }
        disarm()
        armed = button
        button.label = title
        button.armedTint = tint
        relayout()
        disarmTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.disarm()
        }
    }

    private func disarm() {
        disarmTask?.cancel()
        disarmTask = nil
        guard let armed else { return }
        armed.label = nil
        armed.armedTint = nil
        self.armed = nil
        relayout()
    }

    @objc private func pausePressed() {
        disarm()
        isPaused ? onResume?() : onPause?()
    }

    @objc private func restartPressed() {
        confirm(restart, title: "Restart", tint: .labelColor, then: onRestart)
    }

    @objc private func discardPressed() {
        confirm(discard, title: "Discard", tint: .systemRed, then: onDiscard)
    }

    @objc private func stopPressed() {
        disarm()
        onStop?()
    }

    #if DEBUG
    func debugLevel(_ level: Float) {
        meter.debugHold(level)
    }

    func debugArm(_ which: String) {
        switch which {
        case "restart": restartPressed()
        case "discard": discardPressed()
        default: break
        }
        disarmTask?.cancel()
    }
    #endif
}

/// Three bars that rise with the microphone's level, so it's plain the mic is hearing something.
private final class LevelMeter: NSView {
    private static let barWidth: CGFloat = 2.5
    private static let gap: CGFloat = 2
    private static let thresholds: [Float] = [0.12, 0.4, 0.68]
    private var shown: Float = 0
    private var decay: Timer?

    var level: Float = 0 {
        didSet {
            shown = max(shown, Self.loudness(level))
            needsDisplay = true
            startDecay()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Self.barWidth * 3 + Self.gap * 2 + 6).isActive = true
        heightAnchor.constraint(equalToConstant: Design.ControlHeight.regular).isActive = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Perceived loudness from a linear peak: -50 dB and below reads as silence.
    private static func loudness(_ peak: Float) -> Float {
        guard peak > 0 else { return 0 }
        return max(0, min(1, (20 * log10(peak) + 50) / 50))
    }

    private func startDecay() {
        guard decay == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.fall() }
        }
        RunLoop.main.add(timer, forMode: .common)
        decay = timer
    }

    private func fall() {
        shown = max(0, shown - 0.04)
        needsDisplay = true
        if shown == 0 {
            decay?.invalidate()
            decay = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            decay?.invalidate()
            decay = nil
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let heights: [CGFloat] = [6, 9, 12]
        for index in 0..<3 {
            let x = 1 + CGFloat(index) * (Self.barWidth + Self.gap)
            let height = heights[index]
            let rect = NSRect(x: x, y: (bounds.height - height) / 2, width: Self.barWidth, height: height)
            let lit = shown >= Self.thresholds[index]
            (lit ? NSColor.systemGreen : NSColor.tertiaryLabelColor).setFill()
            NSBezierPath(roundedRect: rect, xRadius: Self.barWidth / 2, yRadius: Self.barWidth / 2).fill()
        }
    }

    #if DEBUG
    func debugHold(_ level: Float) {
        shown = level
        needsDisplay = true
    }
    #endif
}
