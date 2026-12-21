import AppKit
import Utilities

/// Prints a still capture: one page, turned to match its shape, at its on-screen size unless it needs to shrink.
enum ImagePrinter {
    static func operation(for image: CGImage, scale: CGFloat, title: String, printInfo base: NSPrintInfo = .shared) -> NSPrintOperation {
        // A copy keeps the shared settings (printer, paper) without the orientation chosen for this image.
        let info = (base.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.orientation = PrintLayout.orientation(pixelWidth: image.width, pixelHeight: image.height) == .landscape ? .landscape : .portrait
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        let printable = info.imageablePageBounds.size
        let size = PrintLayout.printedSize(pixelWidth: image.width, pixelHeight: image.height, scale: scale, printable: printable)
        let view = PrintedImageView(image: image, size: size)
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = title
        operation.printPanel.options.formUnion([.showsOrientation, .showsScaling, .showsPaperSize, .showsPreview])
        return operation
    }

    /// Shows the print panel, as a sheet on window when there is one.
    static func print(_ capture: Capture, title: String, from window: NSWindow?) {
        guard case .image(let image, let scale) = capture.kind else { return }
        let operation = operation(for: image, scale: scale, title: title)
        NSApp.activate()
        if let window {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }
}

private final class PrintedImageView: NSView {
    private let image: CGImage

    init(image: CGImage, size: CGSize) {
        self.image = image
        super.init(frame: NSRect(origin: .zero, size: size))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.interpolationQuality = .high
        context.draw(image, in: bounds)
    }
}
