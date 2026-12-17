import AVFoundation
import AppKit
import OSLog

final class QuickAccessPanel: NSPanel {
    static let shadowPadding: CGFloat = 24

    let capture: Capture
    let cardSize: NSSize
    var onDismiss: (() -> Void)?

    private var autoCloseTask: Task<Void, Never>?
    private var isDismissing = false

    init(capture: Capture, forceHover: Bool, convertToGIF: Bool = false, previewProgress: Double? = nil) {
        self.capture = capture
        let width: CGFloat = 240
        let aspect: CGFloat
        if let image = capture.image, image.width > 0 {
            aspect = CGFloat(image.height) / CGFloat(image.width)
        } else {
            aspect = 9.0 / 16.0
        }
        cardSize = NSSize(width: width, height: min(max((width * aspect).rounded(), 100), 180))

        let padding = Self.shadowPadding
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: cardSize.width + padding * 2, height: cardSize.height + padding * 2),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isFloatingPanel = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let view = QuickAccessView(
            frame: NSRect(origin: .zero, size: frame.size),
            cardRect: NSRect(x: padding, y: padding, width: cardSize.width, height: cardSize.height),
            capture: capture, forceHover: forceHover
        )
        view.panel = self
        contentView = view
        scheduleAutoClose()
        if let previewProgress {
            view.showProgress(previewProgress)
        } else if convertToGIF {
            view.startGIFConversion(finishWithAfterCaptureActions: true)
        }
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        dismiss(animated: true)
    }

    func frame(forCardOrigin origin: NSPoint) -> NSRect {
        NSRect(
            x: origin.x - Self.shadowPadding, y: origin.y - Self.shadowPadding,
            width: cardSize.width + Self.shadowPadding * 2, height: cardSize.height + Self.shadowPadding * 2
        )
    }

    func slideIn(from corner: QuickAccessCorner) {
        let target = frame
        let shift = cardSize.width + Self.shadowPadding + 24
        setFrame(target.offsetBy(dx: corner == .bottomLeft ? -shift : shift, dy: 0), display: false)
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            animator().setFrame(target, display: true)
            animator().alphaValue = 1
        }
    }

    func dismiss(animated: Bool, notify: Bool = true) {
        guard !isDismissing else { return }
        isDismissing = true
        autoCloseTask?.cancel()
        guard animated else { return finishDismiss(notify: notify) }
        let corner = SettingsStore.shared.quickAccessCorner
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().setFrame(frame.offsetBy(dx: corner == .bottomLeft ? -40 : 40, dy: 0), display: true)
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in self?.finishDismiss(notify: notify) }
        }
    }

    private func finishDismiss(notify: Bool) {
        orderOut(nil)
        if notify { onDismiss?() }
    }

    func scheduleAutoClose() {
        autoCloseTask?.cancel()
        let seconds = SettingsStore.shared.quickAccessAutoClose
        guard seconds > 0 else { return }
        autoCloseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            if (contentView as? QuickAccessView)?.isHovering == true {
                scheduleAutoClose()
            } else {
                dismiss(animated: true)
            }
        }
    }
}

private final class QuickAccessView: NSView, NSDraggingSource {
    weak var panel: QuickAccessPanel?
    private(set) var isHovering = false

    private var capture: Capture
    private let cardRect: NSRect
    private let forceHover: Bool
    private let imageLayer = CALayer()
    private let controls = NSView()
    private var thumbnail: NSImage?
    private var mouseDownPoint: NSPoint?
    private var isConverting = false
    private let badge = NSVisualEffectView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private let progressCover = NSView()
    private let progressBar = NSProgressIndicator()

    init(frame: NSRect, cardRect: NSRect, capture: Capture, forceHover: Bool) {
        self.capture = capture
        self.cardRect = cardRect
        self.forceHover = forceHover
        super.init(frame: frame)
        wantsLayer = true
        buildCard()
        buildControls()
        buildBadge()
        buildProgressCover()
        addTrackingArea(NSTrackingArea(rect: cardRect, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
        setHover(forceHover, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func buildCard() {
        let radius: CGFloat = 12
        let shadowLayer = CALayer()
        shadowLayer.frame = cardRect
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = 0.32
        shadowLayer.shadowRadius = 14
        shadowLayer.shadowOffset = CGSize(width: 0, height: -5)
        shadowLayer.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: cardRect.size), cornerWidth: radius, cornerHeight: radius, transform: nil)
        layer?.addSublayer(shadowLayer)

        imageLayer.frame = CGRect(origin: .zero, size: cardRect.size)
        imageLayer.cornerRadius = radius
        imageLayer.cornerCurve = .continuous
        imageLayer.masksToBounds = true
        imageLayer.backgroundColor = NSColor(white: 0.15, alpha: 1).cgColor
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.borderWidth = 0.5
        imageLayer.borderColor = NSColor(white: 0.5, alpha: 0.35).cgColor
        shadowLayer.addSublayer(imageLayer)

        switch capture.kind {
        case .image(let image, _):
            setThumbnail(image.thumbnail(maxPixelSize: Int(max(cardRect.width, cardRect.height) * 2)))
        case .video(let url, _):
            Task { [weak self] in
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 480, height: 480)
                if let image = try? await generator.image(at: .zero).image {
                    self?.setThumbnail(image)
                }
            }
        }
    }

    private func setThumbnail(_ image: CGImage) {
        imageLayer.contents = image
        thumbnail = NSImage(cgImage: image, size: cardRect.size)
    }

    private func buildControls() {
        controls.subviews.forEach { $0.removeFromSuperview() }
        controls.frame = cardRect
        controls.wantsLayer = true
        controls.layer?.cornerRadius = 12
        controls.layer?.cornerCurve = .continuous
        controls.layer?.backgroundColor = NSColor(white: 0, alpha: 0.42).cgColor
        addSubview(controls)

        let inset: CGFloat = 8
        let iconSize: CGFloat = 26
        let bounds = controls.bounds
        func place(_ button: NSButton, x: CGFloat, y: CGFloat) {
            button.frame = NSRect(x: x, y: y, width: button.frame.width, height: button.frame.height)
            controls.addSubview(button)
        }

        place(OverlayButton(symbol: "xmark", size: iconSize, help: "Close") { [weak self] in self?.panel?.dismiss(animated: true) },
              x: inset, y: bounds.maxY - inset - iconSize)
        if !capture.isVideo {
            place(OverlayButton(symbol: "pin.fill", size: iconSize, help: "Pin to screen") { [weak self] in self?.pin() },
                  x: bounds.maxX - inset - iconSize, y: bounds.maxY - inset - iconSize)
            place(OverlayButton(symbol: "pencil", size: iconSize, help: "Annotate") { [weak self] in self?.annotate() },
                  x: bounds.maxX - inset - iconSize, y: inset)
        }

        var pills = [
            OverlayButton(title: "Copy", help: "Copy to clipboard") { [weak self] in self?.copyCapture() },
            OverlayButton(title: "Save", help: "Save to folder") { [weak self] in self?.saveCapture() },
        ]
        if capture.isVideo && !capture.isGIF {
            pills.append(OverlayButton(title: "GIF", help: "Convert to GIF") { [weak self] in
                self?.startGIFConversion(finishWithAfterCaptureActions: false)
            })
        }
        let gap: CGFloat = 8
        let total = pills.reduce(-gap) { $0 + $1.frame.width + gap }
        var x = (bounds.width - total) / 2
        for pill in pills {
            place(pill, x: x.rounded(), y: ((bounds.height - pill.frame.height) / 2).rounded())
            x += pill.frame.width + gap
        }
    }

    private func setHover(_ hovering: Bool, animated: Bool) {
        isHovering = hovering || forceHover
        let alpha: CGFloat = isHovering && !isConverting ? 1 : 0
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                controls.animator().alphaValue = alpha
            }
        } else {
            controls.alphaValue = alpha
        }
    }

    override func mouseEntered(with event: NSEvent) { setHover(true, animated: true) }
    override func mouseExited(with event: NSEvent) { setHover(false, animated: true) }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2 && !capture.isVideo { annotate() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, !isConverting else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - start.x, point.y - start.y) > 4 else { return }
        mouseDownPoint = nil
        do {
            let url = try OutputService.shared.fileForDragging(capture)
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(cardRect, contents: thumbnail)
            let session = beginDraggingSession(with: [item], event: event, source: self)
            session.animatesToStartingPositionsOnCancelOrFail = true
        } catch {
            HUD.show("Couldn't prepare the file", symbol: "exclamationmark.triangle")
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation != [] { panel?.dismiss(animated: true) }
    }

    private func copyCapture() {
        OutputService.shared.copy(capture)
        HUD.show("Copied to clipboard", symbol: "doc.on.clipboard")
        panel?.dismiss(animated: true)
    }

    private func saveCapture() {
        do {
            let url = try capture.fileURL ?? OutputService.shared.save(capture, moving: capture.isVideo)
            HUD.show("Saved to \(url.deletingLastPathComponent().lastPathComponent)", symbol: "checkmark.circle")
            panel?.dismiss(animated: true)
        } catch {
            HUD.show("Couldn't save the capture", symbol: "exclamationmark.triangle")
        }
    }

    private func buildBadge() {
        badge.material = .hudWindow
        badge.state = .active
        badge.blendingMode = .withinWindow
        badge.appearance = NSAppearance(named: .vibrantDark)
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 9
        badge.layer?.masksToBounds = true
        badgeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        badgeLabel.textColor = .white
        badge.addSubview(badgeLabel)
        badge.isHidden = true
        addSubview(badge)
        guard capture.isVideo else { return }
        if capture.isGIF {
            setBadge("GIF")
        }
        loadDuration()
    }

    private func loadDuration() {
        guard case .video(let video, _) = capture.kind, !capture.isGIF else { return }
        Task { [weak self] in
            guard let seconds = try? await AVURLAsset(url: video).load(.duration).seconds, seconds.isFinite else { return }
            let total = Int(seconds.rounded())
            self?.setBadge(String(format: "%d:%02d", total / 60, total % 60))
        }
    }

    private func setBadge(_ text: String) {
        badgeLabel.stringValue = text
        badgeLabel.sizeToFit()
        let size = NSSize(width: badgeLabel.frame.width + 16, height: 20)
        badge.frame = NSRect(x: cardRect.minX + 8, y: cardRect.minY + 8, width: size.width, height: size.height)
        badgeLabel.frame.origin = NSPoint(x: 8, y: ((size.height - badgeLabel.frame.height) / 2).rounded())
        badge.isHidden = false
    }

    private func buildProgressCover() {
        progressCover.frame = cardRect
        progressCover.wantsLayer = true
        progressCover.layer?.cornerRadius = 12
        progressCover.layer?.cornerCurve = .continuous
        progressCover.layer?.backgroundColor = NSColor(white: 0, alpha: 0.55).cgColor
        progressCover.isHidden = true

        let title = NSTextField(labelWithString: "Converting to GIF")
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .white
        title.sizeToFit()
        title.frame.origin = NSPoint(x: ((cardRect.width - title.frame.width) / 2).rounded(), y: (cardRect.height / 2 + 6).rounded())
        progressCover.addSubview(title)

        progressBar.style = .bar
        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.controlSize = .small
        progressBar.appearance = NSAppearance(named: .darkAqua)
        progressBar.frame = NSRect(x: 36, y: (cardRect.height / 2 - 14).rounded(), width: cardRect.width - 72, height: 8)
        progressCover.addSubview(progressBar)
        addSubview(progressCover)
    }

    func showProgress(_ value: Double) {
        isConverting = true
        progressCover.isHidden = false
        badge.isHidden = true
        progressBar.doubleValue = value
        setHover(false, animated: false)
    }

    /// Converts the recording to a GIF, showing progress on the thumbnail. A Record GIF run
    /// then applies the after-capture settings to the GIF.
    func startGIFConversion(finishWithAfterCaptureActions: Bool) {
        guard !isConverting, case .video(let video, nil) = capture.kind else { return }
        showProgress(0)
        let settings = SettingsStore.shared
        let target = video.deletingPathExtension().appendingPathExtension("gif")
        Task { [weak self] in
            do {
                try await GIFConverter.convert(video: video, to: target, fps: settings.gifFPS, maxWidth: settings.gifMaxWidth) { value in
                    Task { @MainActor in self?.progressBar.doubleValue = value }
                }
                self?.conversionFinished(gif: target, afterCaptureActions: finishWithAfterCaptureActions)
            } catch {
                Logger.pellicle.error("GIF conversion failed: \(error.localizedDescription, privacy: .public)")
                HUD.show("Couldn't convert to GIF", symbol: "exclamationmark.triangle")
                self?.conversionFailed(afterCaptureActions: finishWithAfterCaptureActions)
            }
        }
    }

    private func conversionFinished(gif: URL, afterCaptureActions: Bool) {
        guard case .video(let video, _) = capture.kind else { return }
        capture.kind = .video(video, gifURL: gif)
        isConverting = false
        progressCover.isHidden = true
        setBadge("GIF")
        buildControls()
        if afterCaptureActions {
            AppCoordinator.shared.didCapture(capture, showQuickAccess: false)
        } else {
            HUD.show("GIF ready", symbol: "checkmark.circle")
        }
    }

    private func conversionFailed(afterCaptureActions: Bool) {
        isConverting = false
        progressCover.isHidden = true
        badge.isHidden = false
        if afterCaptureActions {
            AppCoordinator.shared.didCapture(capture, showQuickAccess: false)
        }
    }

    private func annotate() {
        AppCoordinator.shared.perform(.annotate(capture), userInitiated: true)
        panel?.dismiss(animated: true)
    }

    private func pin() {
        AppCoordinator.shared.perform(.pin(capture), userInitiated: true)
        panel?.dismiss(animated: true)
    }
}

private final class OverlayButton: NSButton {
    private let handler: () -> Void

    init(symbol: String, size: CGFloat, help: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .bold))
        imagePosition = .imageOnly
        configure(help: help, radius: size / 2)
    }

    init(title: String, help: String, handler: @escaping () -> Void) {
        self.handler = handler
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let width = max(64, ceil((title as NSString).size(withAttributes: [.font: font]).width) + 28)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 28))
        attributedTitle = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: NSColor(white: 0.1, alpha: 1)])
        configure(help: help, radius: 14)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func configure(help: String, radius: CGFloat) {
        isBordered = false
        bezelStyle = .regularSquare
        contentTintColor = NSColor(white: 0.1, alpha: 1)
        toolTip = help
        setAccessibilityLabel(help)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.backgroundColor = NSColor(white: 1, alpha: 0.94).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 3
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        target = self
        action = #selector(run)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func run() {
        handler()
    }
}
