#if DEBUG
import AppKit
import Imaging
import OSLog
import Stitching

/// Debug-only entry points for checking stitching and the scrolling capture UI from files.
enum ScrollCaptureDebug {
    /// Stitches every PNG in a folder (sorted by name) and writes the result plus a short report.
    static func stitch(directory: URL?, output: URL?) {
        guard let directory, let output else {
            Logger.pellicle.error("debug/stitch needs dir and out")
            return
        }
        let loaded = frames(in: directory)
        guard !loaded.images.isEmpty else {
            Logger.pellicle.error("debug/stitch found no PNG frames in \(directory.path, privacy: .public)")
            return
        }
        let scale = loaded.scale
        Task.detached {
            let start = Date()
            guard let result = ScrollStitcher.stitch(loaded.images) else {
                Logger.pellicle.error("debug/stitch could not compose")
                return
            }
            let elapsed = Date().timeIntervalSince(start)
            do {
                try ImageEncoder.encode(result.image, as: .png, scale: scale).write(to: output, options: .atomic)
                let lines = result.outcomes.enumerated().map { "\(loaded.names[$0.offset]) \($0.element)" }
                let report = lines.joined(separator: "\n")
                    + "\nsize \(result.image.width)x\(result.image.height) in \(String(format: "%.3f", elapsed))s\n"
                try report.write(to: output.appendingPathExtension("txt"), atomically: true, encoding: .utf8)
                Logger.pellicle.info("debug/stitch wrote \(output.path, privacy: .public)")
            } catch {
                Logger.pellicle.error("debug/stitch failed to write: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    static func showHUD(x: String?, y: String?, w: String?, h: String?, state: String, directory: URL?, appearance: String?, limit: String? = nil) {
        guard let x = x.flatMap(Double.init), let y = y.flatMap(Double.init),
              let w = w.flatMap(Double.init), let h = h.flatMap(Double.init), w > 0, h > 0 else {
            Logger.pellicle.error("debug/scroll-hud needs numeric x, y, w and h")
            return
        }
        let images = directory.map { frames(in: $0).images } ?? []
        let look: NSAppearance? = switch appearance {
        case "dark": NSAppearance(named: .darkAqua)
        case "light": NSAppearance(named: .aqua)
        default: nil
        }
        ScrollCaptureController.shared.debugPresent(
            area: CGRect(x: x, y: y, width: w, height: h), state: state, frames: images, appearance: look, limit: limit.flatMap(Int.init)
        )
    }

    private static func frames(in directory: URL) -> (images: [CGImage], names: [String], scale: CGFloat) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let pngs = files
            .filter { $0.pathExtension.lowercased() == "png" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var images: [CGImage] = []
        var names: [String] = []
        var scale: CGFloat = 1
        for url in pngs {
            guard let loaded = ImageEncoder.load(contentsOf: url) else { continue }
            images.append(loaded.image)
            names.append(url.lastPathComponent)
            scale = loaded.scale
        }
        return (images, names, scale)
    }
}
#endif
