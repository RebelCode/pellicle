#if DEBUG
import AppKit
import Imaging
import PDFKit
import Recording
import UniformTypeIdentifiers
import Utilities

/// Suite "extras": click highlight styles, printing, the clipboard image, the desktop cover and the Share entries.
/// Nothing touches the real clipboard or a printer: the clipboard checks use a private pasteboard and print jobs go to PDF.
extension DebugSelfTest {
    static func extras() async {
        await clickHighlight()
        printing()
        clipboard()
        await desktopCover()
        await sharing()
    }

    // MARK: Click highlight

    private static func clickHighlight() async {
        let settings = SettingsStore.shared
        let saved = settings.recordingClickStyle
        defer { settings.recordingClickStyle = saved }
        let still = ClickHighlightStyle(tint: .yellow, size: .large, shape: .filled, animated: false)
        settings.recordingClickStyle = still
        let reread = SettingsStore(defaults: QuietMode.settingsDefaults).recordingClickStyle
        check("click style persists", reread == still, "\(reread)")

        let rect = cornerRect(width: 240, height: 160)
        let window = ClickHighlightWindow(globalRect: rect)
        window.orderFrontRegardless()
        defer { window.stop() }
        let center = NSPoint(x: window.frame.midX, y: window.frame.midY)
        window.pulse(atScreen: center, holdFor: 0.6)
        let marks = window.contentView?.layer?.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []
        let mark = marks.first
        let fill = mark?.fillColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }
        let markWidth: CGFloat = mark?.bounds.width ?? 0
        let markAnimations = mark?.animationKeys() ?? []
        check("a still click draws one mark at full size", marks.count == 1 && markWidth == 76 && markAnimations.isEmpty,
              "marks \(marks.count) width \(markWidth) animations \(markAnimations)")
        let isYellow = fill.map { $0.redComponent > 0.9 && $0.greenComponent > 0.7 && $0.blueComponent < 0.1 } ?? false
        let fillAlpha: CGFloat = fill?.alphaComponent ?? 0
        check("filled yellow has no stroke", mark?.strokeColor == nil && isYellow && abs(fillAlpha - 0.5) < 0.01, fill.map { "\($0)" } ?? "no fill")
        await pause(0.3)
        check("a still click stays while held", window.contentView?.layer?.sublayers?.isEmpty == false, "")
        let gone = await waitFor(1.5) { window.contentView?.layer?.sublayers?.isEmpty ?? true ? true : nil }
        check("a still click goes once released", gone == true, "")
        window.stop()

        settings.recordingClickStyle = ClickHighlightStyle(tint: .purple, size: .small, shape: .ring, animated: true)
        let pulsing = ClickHighlightWindow(globalRect: rect)
        pulsing.orderFrontRegardless()
        defer { pulsing.stop() }
        pulsing.pulse(atScreen: center)
        let pulseLayers: [CALayer] = pulsing.contentView?.layer?.sublayers ?? []
        let ring = pulseLayers.first as? CAShapeLayer
        let isPulsing = ring?.animation(forKey: "pulse") != nil
        let ringWidth: CGFloat = ring?.bounds.width ?? 0
        let lineWidth: CGFloat = ring?.lineWidth ?? 0
        let stroked = ring?.strokeColor != nil
        check("an animated click grows and fades", isPulsing && ringWidth == 40 && lineWidth >= 2 && stroked, "width \(ringWidth) line \(lineWidth)")
        let cleared = await waitFor(2) { pulsing.contentView?.layer?.sublayers?.isEmpty ?? true ? true : nil }
        check("an animated click removes itself", cleared == true, CGDisplayIsAsleep(CGMainDisplayID()) != 0 ? "display asleep" : "")
    }

    // MARK: Printing

    private static func printing() {
        for (width, height, scale, landscape) in [(1600, 800, 2.0, true), (600, 1400, 1.0, false)] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-print-\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: url) }
            let info = NSPrintInfo()
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
            let operation = ImagePrinter.operation(for: pattern(width: width, height: height), scale: scale, title: "Self-test", printInfo: info)
            operation.showsPrintPanel = false
            operation.showsProgressPanel = false
            let ran = operation.run()
            let document = PDFDocument(url: url)
            let page = document?.page(at: 0)?.bounds(for: .mediaBox) ?? .zero
            let name = "\(width)×\(height)"
            check("prints \(name) to one page", ran && document?.pageCount == 1, "ran \(ran) pages \(document?.pageCount ?? 0)")
            check("\(name) prints \(landscape ? "landscape" : "portrait")", landscape ? page.width > page.height : page.height > page.width, NSStringFromRect(page))
            let printed = operation.view?.frame.size ?? .zero
            let expected = PrintLayout.printedSize(pixelWidth: width, pixelHeight: height, scale: scale, printable: operation.printInfo.imageablePageBounds.size)
            check("\(name) prints at its point size or shrunk to fit", printed == expected && printed.width <= CGFloat(width) / scale,
                  "view \(NSStringFromSize(printed)) expected \(NSStringFromSize(expected))")
        }
    }

    // MARK: Clipboard

    private static func clipboard() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.pellicle.selftest.\(ProcessInfo.processInfo.processIdentifier)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        check("an empty clipboard has no image", !ClipboardImage.isAvailable(on: pasteboard) && ClipboardImage.read(from: pasteboard) == nil, "")
        pasteboard.clearContents()
        pasteboard.setString("just text", forType: .string)
        check("text alone isn't an image", !ClipboardImage.isAvailable(on: pasteboard), "")

        let image = pattern(width: 320, height: 200)
        pasteboard.clearContents()
        if let png = try? ImageEncoder.encode(image, as: .png, scale: 2) { pasteboard.setData(png, forType: .png) }
        let read = ClipboardImage.read(from: pasteboard)
        if case .image(let capture)? = read, case .image(let pixels, let scale) = capture.kind {
            check("a copied 2x PNG opens at 2x", ClipboardImage.isAvailable(on: pasteboard) && scale == 2 && pixels.width == 320 && pixels.height == 200,
                  "scale \(scale) \(pixels.width)×\(pixels.height)")
        } else {
            check("a copied 2x PNG opens at 2x", false, "read \(String(describing: read))")
        }

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-clip-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try? ImageEncoder.encode(image, as: .png).write(to: file)
        pasteboard.clearContents()
        // Finder puts the file's icon beside the file URL; the file must win.
        pasteboard.writeObjects([file as NSURL, NSWorkspace.shared.icon(forFile: file.path)])
        if case .file(let url)? = ClipboardImage.read(from: pasteboard) {
            check("a copied image file opens the file, not its icon", url.standardizedFileURL == file.standardizedFileURL, url.path)
        } else {
            check("a copied image file opens the file, not its icon", false, "not a file")
        }
        let text = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-clip-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: text) }
        try? Data("x".utf8).write(to: text)
        pasteboard.clearContents()
        pasteboard.writeObjects([text as NSURL])
        check("a copied text file isn't an image", !ClipboardImage.isAvailable(on: pasteboard), "")
    }

    // MARK: Desktop cover

    private static func desktopCover() async {
        let cover = DesktopCover.shared
        let screens = NSScreen.screens
        let widgetLayer = Int(CGWindowLevelForKey(.desktopIconWindow)) + 2
        check("cover level clears icons and widgets, under apps", DesktopCover.level.rawValue > widgetLayer && DesktopCover.level.rawValue < NSWindow.Level.normal.rawValue,
              "\(DesktopCover.level.rawValue)")
        cover.set(true)
        defer { cover.set(false) }
        let windows = cover.debugWindows
        check("one cover per display", windows.count == screens.count && windows.allSatisfy(\.isVisible), "covers \(windows.count) screens \(screens.count)")
        check("covers match their displays", zip(windows, screens).allSatisfy { $0.frame == $1.frame },
              windows.map { NSStringFromRect($0.frame) }.joined(separator: " "))
        check("covers never take focus", windows.allSatisfy { !$0.canBecomeKey && !$0.canBecomeMain && ($0 as? NSPanel)?.styleMask.contains(.nonactivatingPanel) == true }, "")
        check("captures keep the cover", cover.windowIDs.count == screens.count, "\(cover.windowIDs.count)")
        let pictured = await waitFor(4) { cover.debugHasPictures ? true : nil }
        check("covers show the wallpaper", pictured == true, "")
        if let picture = windows.first?.contentView?.layer?.contents {
            let image = picture as! CGImage
            info("cover picture", "\(image.width)×\(image.height) for \(NSStringFromSize(screens[0].frame.size)) at \(screens[0].backingScaleFactor)x")
        }
        let order = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let ids = order.compactMap { $0[kCGWindowNumber as String] as? Int }
        let iconLayer = Int(CGWindowLevelForKey(.desktopIconWindow))
        let finderDesktop = order.firstIndex { ($0[kCGWindowOwnerName as String] as? String) == "Finder" && ($0[kCGWindowLayer as String] as? Int) == iconLayer }
        let coverIndex = windows.first.flatMap { window in ids.firstIndex(of: window.windowNumber) }
        if let finderDesktop, let coverIndex {
            check("cover sits in front of the desktop icons", coverIndex < finderDesktop, "cover \(coverIndex) icons \(finderDesktop)")
        } else {
            info("cover order", "cover \(String(describing: coverIndex)) icons \(String(describing: finderDesktop))")
        }
        let menuOn = StatusMenu().describe()
        check("menu ticks Hide Desktop Icons", menuOn.contains("Hide Desktop Icons  (on)"), "")
        cover.set(false)
        check("turning it off removes every cover", cover.windowIDs.isEmpty && windows.allSatisfy { !$0.isVisible }, "")
        let menuOff = StatusMenu().describe()
        check("menu unticks Hide Desktop Icons", menuOff.contains("Hide Desktop Icons") && !menuOff.contains("Hide Desktop Icons  (on)"), "")
        check("menu has Open from Clipboard", menuOff.contains("Open from Clipboard"), "")
    }

    // MARK: Share

    private static func sharing() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-share-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try? ImageEncoder.encode(pattern(width: 200, height: 120), as: .png).write(to: file)
        let offered = Sharing.debugDescribe([file])
        check("the Share item opens the system's services", offered.contains("action") && !offered.contains("action none") || offered.hasPrefix("submenu: ") && offered.count > 10, offered)

        QuickAccessController.shared.show(Capture(kind: .image(pattern(width: 400, height: 260), scale: 2)), forceHover: true)
        guard let panel = await waitFor(5, { quickAccessPanels.last }) else {
            check("quick access card", false, "none")
            return
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        let share = buttons(in: panel.contentView).first { $0.toolTip == "Share" }
        let annotate = buttons(in: panel.contentView).first { $0.toolTip == "Annotate" }
        check("card has a Share button beside Annotate", share != nil && annotate != nil && (share?.frame.maxX ?? 0) < (annotate?.frame.minX ?? 0)
              && share?.frame.minY == annotate?.frame.minY, "share \(share.map { NSStringFromRect($0.frame) } ?? "none")")
        check("card menu has Share", panel.debugMenuTitles.contains("Share\u{2026}"), panel.debugMenuTitles.joined(separator: " | "))
        panel.dismiss(animated: false)

        PinController.shared.pin(capture: Capture(kind: .image(pattern(width: 300, height: 200), scale: 2)), sendToBack: true)
        if let window = pinWindows().last, let content = window.contentView,
           let event = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: 0,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
            let titles = content.menu(for: event)?.items.map(\.title) ?? []
            check("pin menu has Share", titles.contains("Share\u{2026}"), titles.joined(separator: ", "))
        } else {
            check("pin menu has Share", false, "no pin")
        }
        PinController.shared.closeAll()
    }
}
#endif
