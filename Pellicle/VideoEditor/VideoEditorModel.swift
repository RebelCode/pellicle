import Annotation
import AVFoundation
import Observation
import OSLog
import Trimming
import Utilities

enum VideoExportFormat: String, CaseIterable, Identifiable {
    case mp4
    case gif

    var id: Self { self }
    var title: String { self == .mp4 ? "MP4" : "GIF" }
    var fileExtension: String { rawValue }
}

enum VideoQuality: String, CaseIterable, Identifiable {
    case high
    case medium
    case small

    var id: Self { self }
    var title: String { rawValue.capitalized }

    /// Screen content compresses well, so these sit below camera-footage rates.
    func bitsPerPixel(hevc: Bool) -> Double {
        let base: Double = switch self {
        case .high: 0.12
        case .medium: 0.07
        case .small: 0.035
        }
        return hevc ? base * 0.65 : base
    }
}

extension RecordingCodec {
    var title: String { self == .h264 ? "H.264" : "HEVC" }
    var avCodec: AVVideoCodecType { self == .h264 ? .h264 : .hevc }
}

@Observable
final class VideoEditorModel {
    enum Delivery {
        case save
        case saveAs(URL)
        case copy
    }

    static let shortSides = [2160, 1440, 1080, 720, 480]
    static let gifFrameRates = [10, 15, 24, 30]
    static let gifWidths = [1280, 960, 800, 640, 480, 320]

    let url: URL
    let createdAt: Date
    let asset: AVURLAsset
    let player: AVPlayer
    let duration: Double
    /// Upright size in pixels.
    let pixelSize: CGSize
    let frameRate: Double
    let hasAudio: Bool
    let sourceCodec: RecordingCodec?

    private(set) var trim: TrimRange
    private var trimHistory = UndoHistory<TrimRange>()
    private(set) var currentTime: Double = 0
    private(set) var rate: Float = 0
    var isScrubbing = false
    var showsExportOptions = false
    var isMuted = false { didSet { player.isMuted = isMuted } }
    var volume: Float = 1 { didSet { player.volume = volume } }

    var format: VideoExportFormat { didSet { settings.videoExportFormat = format.rawValue } }
    var codec: RecordingCodec { didSet { settings.videoExportCodec = codec } }
    var quality: VideoQuality { didSet { settings.videoExportQuality = quality.rawValue } }
    /// 0 keeps the recording's size.
    var shortSide: Int { didSet { settings.videoExportShortSide = shortSide } }
    var gifFPS: Int { didSet { settings.gifFPS = gifFPS } }
    /// 0 keeps the recording's width.
    var gifWidth: Int { didSet { settings.gifMaxWidth = gifWidth } }

    /// The frame around the recording: background, padding, corners, shadow and canvas shape. Previewed live, applied on export.
    var backdrop: BeautifyStyle {
        didSet {
            guard backdrop != oldValue else { return }
            settings.videoBackdrop = backdrop
            keepExportSizesAvailable()
            refreshPreview()
        }
    }
    var showsBackdropPanel = false

    /// Nil while idle, 0...1 while an export runs.
    private(set) var exportProgress: Double?
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    /// The colour along the recording's edges, for the balanced background and the inset band.
    @ObservationIgnored private var edgeTask: Task<RGBAColor?, Never>?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var observers: [Task<Void, Never>] = []
    @ObservationIgnored private var seekInFlight = false
    @ObservationIgnored private var pendingSeek: Double?
    @ObservationIgnored private let settings = SettingsStore.shared

    static func load(url: URL, createdAt: Date) async throws -> VideoEditorModel {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let duration = try await asset.load(.duration).seconds
        guard let track = try await asset.loadTracks(withMediaType: .video).first, duration.isFinite, duration > 0 else {
            throw VideoExporter.ExportError.noVideo
        }
        let (size, transform, nominal, minFrame, formats) = try await track.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .minFrameDuration, .formatDescriptions
        )
        let hasAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        let upright = CGRect(origin: .zero, size: size).applying(transform).standardized.size
        var frameRate = minFrame.isValid && minFrame.seconds > 0 ? 1 / minFrame.seconds : Double(nominal)
        if !(1...240).contains(frameRate) { frameRate = 30 }
        let codec: RecordingCodec? = switch formats.first.map(CMFormatDescriptionGetMediaSubType) {
        case kCMVideoCodecType_H264: .h264
        case kCMVideoCodecType_HEVC: .hevc
        default: nil
        }
        return VideoEditorModel(
            url: url, createdAt: createdAt, asset: asset, duration: duration, pixelSize: upright,
            frameRate: frameRate.rounded(), hasAudio: hasAudio, sourceCodec: codec
        )
    }

    private init(url: URL, createdAt: Date, asset: AVURLAsset, duration: Double, pixelSize: CGSize, frameRate: Double, hasAudio: Bool, sourceCodec: RecordingCodec?) {
        self.url = url
        self.createdAt = createdAt
        self.asset = asset
        self.duration = duration
        self.pixelSize = pixelSize
        self.frameRate = frameRate
        self.hasAudio = hasAudio
        self.sourceCodec = sourceCodec
        trim = TrimRange(duration: duration, minimumLength: min(duration, max(0.1, 2 / frameRate)))
        format = VideoExportFormat(rawValue: settings.videoExportFormat) ?? .mp4
        codec = settings.videoExportCodec
        quality = VideoQuality(rawValue: settings.videoExportQuality) ?? .high
        let shorter = Int(min(pixelSize.width, pixelSize.height))
        shortSide = settings.videoExportShortSide < shorter ? settings.videoExportShortSide : 0
        gifFPS = settings.gifFPS
        gifWidth = settings.gifMaxWidth < Int(pixelSize.width) ? settings.gifMaxWidth : 0
        backdrop = settings.videoBackdrop

        let item = AVPlayerItem(asset: asset)
        player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        player.preventsDisplaySleepDuringVideoPlayback = false
        observe(item)
        edgeTask = Task { [url] in await Self.readEdgeColor(of: url) }
    }

    func tearDown() {
        exportTask?.cancel()
        previewTask?.cancel()
        edgeTask?.cancel()
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        observers.forEach { $0.cancel() }
        observers = []
    }

    // MARK: Playback

    var isPlaying: Bool { rate != 0 }

    func togglePlayback() {
        isPlaying ? pause() : play(rate: 1)
    }

    func pause() {
        player.pause()
    }

    /// Plays at rate, rewinding to the in point first when the playhead sits at the out point (or the reverse when playing backwards).
    func play(rate newRate: Float) {
        let frame = 1 / frameRate
        if newRate > 0 && currentTime >= trim.end - frame / 2 {
            seek(to: trim.start)
        } else if newRate < 0 && currentTime <= trim.start + frame / 2 {
            seek(to: trim.end)
        }
        if newRate < 0 && player.currentItem?.canPlayReverse != true { return }
        player.rate = newRate
    }

    /// J and L: each press in the same direction doubles the speed, up to 8x.
    func shuttle(forward: Bool) {
        let current = player.rate
        if forward {
            play(rate: current > 0 ? min(current * 2, 8) : 1)
        } else {
            play(rate: current < 0 ? max(current * 2, -8) : -1)
        }
    }

    func step(frames: Int) {
        pause()
        let frame = 1 / frameRate
        let snapped = TrimRange.snap(currentTime, frameRate: frameRate)
        seek(to: trim.clamp(snapped + Double(frames) * frame))
    }

    func jump(seconds: Double) {
        seek(to: trim.clamp(currentTime + seconds))
    }

    /// Moves the picture to time at once and coalesces the seeks behind it, so scrubbing never queues up stale frames.
    func seek(to time: Double) {
        currentTime = min(max(time, 0), duration)
        pendingSeek = currentTime
        if !seekInFlight { runPendingSeek() }
    }

    private func runPendingSeek() {
        guard let target = pendingSeek else {
            seekInFlight = false
            return
        }
        pendingSeek = nil
        seekInFlight = true
        Task {
            await player.seek(to: CMTime(seconds: target, preferredTimescale: 60_000), toleranceBefore: .zero, toleranceAfter: .zero)
            runPendingSeek()
        }
    }

    // MARK: Trim

    func setTrimStart(_ time: Double) {
        trim.setStart(TrimRange.snap(time, frameRate: frameRate))
        updatePlaybackBounds()
        seek(to: trim.start)
    }

    func setTrimEnd(_ time: Double) {
        trim.setEnd(TrimRange.snap(time, frameRate: frameRate))
        updatePlaybackBounds()
        seek(to: trim.end)
    }

    /// I and O: cut at the playhead.
    func markIn() {
        editTrim { $0.setStart(TrimRange.snap(currentTime, frameRate: frameRate)) }
    }

    func markOut() {
        editTrim { $0.setEnd(TrimRange.snap(currentTime, frameRate: frameRate)) }
    }

    func resetTrim() {
        editTrim { $0.reset() }
    }

    /// Wraps a handle drag so the whole drag undoes in one step.
    func beginTrimEdit() {
        trimHistory.checkpoint(trim)
    }

    func endTrimEdit() {
        trimHistory.discardCheckpointIfUnchanged(trim)
    }

    var canUndoTrim: Bool { trimHistory.canUndo }
    var canRedoTrim: Bool { trimHistory.canRedo }

    func undoTrim() {
        guard let previous = trimHistory.undo(from: trim) else { return }
        restore(previous)
    }

    func redoTrim() {
        guard let next = trimHistory.redo(from: trim) else { return }
        restore(next)
    }

    private func editTrim(_ change: (inout TrimRange) -> Void) {
        beginTrimEdit()
        change(&trim)
        endTrimEdit()
        updatePlaybackBounds()
        seek(to: trim.clamp(currentTime))
    }

    private func restore(_ range: TrimRange) {
        trim = range
        updatePlaybackBounds()
        seek(to: trim.clamp(currentTime))
    }

    private func updatePlaybackBounds() {
        guard let item = player.currentItem else { return }
        item.forwardPlaybackEndTime = trim.isFullLength() ? .invalid : CMTime(seconds: trim.end, preferredTimescale: 60_000)
        item.reversePlaybackEndTime = trim.start > 0 ? CMTime(seconds: trim.start, preferredTimescale: 60_000) : .invalid
    }

    private func observe(_ item: AVPlayerItem) {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.playerTicked(time.seconds) }
        }
        let player = player
        observers.append(Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: AVPlayer.rateDidChangeNotification, object: player) {
                guard let self else { return }
                rate = player.rate
            }
        })
        observers.append(Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: AVPlayerItem.didPlayToEndTimeNotification, object: item) {
                guard let self else { return }
                rate = 0
                currentTime = player.rate < 0 ? trim.start : trim.end
            }
        })
    }

    private func playerTicked(_ time: Double) {
        guard !seekInFlight, !isScrubbing, time.isFinite else { return }
        currentTime = min(max(time, 0), duration)
    }

    // MARK: Backdrop

    /// The picture's pixel size before export scaling: the framed canvas with a backdrop, else the recording.
    var canvasSize: CGSize {
        backdrop.enabled ? FramedVideo.canvasSize(contentSize: pixelSize, style: backdrop) : pixelSize
    }

    /// Nil without a backdrop, so the export keeps its plain scaling path.
    private func pipeline(outputSize: CGSize) async -> VideoFramePipeline? {
        guard backdrop.enabled else { return nil }
        let edge = await edgeTask?.value
        guard let framed = FramedVideo(style: backdrop, contentSize: pixelSize, outputSize: outputSize, edgeColor: edge) else { return nil }
        return VideoFramePipeline(outputSize: framed.outputSize, backdrop: framed)
    }

    /// Puts the backdrop on the player, drawn small enough to keep playback smooth; slider drags coalesce into one rebuild.
    private func refreshPreview() {
        previewTask?.cancel()
        guard let item = player.currentItem else { return }
        guard backdrop.enabled else {
            item.videoComposition = nil
            redrawIfPaused()
            return
        }
        let style = backdrop
        let content = pixelSize
        let canvas = canvasSize
        let factor = min(1, 2048 / max(canvas.width, canvas.height, 1))
        let output = CGSize(width: (canvas.width * factor).rounded(), height: (canvas.height * factor).rounded())
        previewTask = Task {
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            let edge = await edgeTask?.value
            guard let framed = await Self.frame(style: style, contentSize: content, outputSize: output, edgeColor: edge), !Task.isCancelled else { return }
            let pipeline = VideoFramePipeline(outputSize: framed.outputSize, backdrop: framed)
            guard let composition = try? await pipeline.composition(for: asset, frameRate: frameRate), !Task.isCancelled else { return }
            item.videoComposition = composition
            redrawIfPaused()
        }
    }

    /// A smaller canvas can drop the chosen size preset; fall back to the original size rather than show no choice.
    private func keepExportSizesAvailable() {
        if shortSide > 0 && !availableShortSides.contains(shortSide) { shortSide = 0 }
        if gifWidth > 0 && !availableGIFWidths.contains(gifWidth) { gifWidth = 0 }
    }

    /// A paused player keeps showing the old frame until it's asked for one again.
    private func redrawIfPaused() {
        if !isPlaying { seek(to: currentTime) }
    }

    @concurrent
    private static func frame(style: BeautifyStyle, contentSize: CGSize, outputSize: CGSize, edgeColor: RGBAColor?) async -> FramedVideo? {
        FramedVideo(style: style, contentSize: contentSize, outputSize: outputSize, edgeColor: edgeColor)
    }

    @concurrent
    private static func readEdgeColor(of url: URL) async -> RGBAColor? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        guard let frame = try? await generator.image(at: .zero).image else { return nil }
        return BeautifyBackdrop.edgeColor(of: frame)
    }

    // MARK: Export

    var isExporting: Bool { exportProgress != nil }

    var mp4Size: (width: Int, height: Int) {
        ExportSizing.size(width: Int(canvasSize.width), height: Int(canvasSize.height), shortSide: shortSide > 0 ? shortSide : nil)
    }

    var gifSize: (width: Int, height: Int) {
        ExportSizing.size(width: Int(canvasSize.width), height: Int(canvasSize.height), maxWidth: gifWidth > 0 ? gifWidth : nil)
    }

    /// Short-side presets smaller than the picture; bigger ones would only upscale.
    var availableShortSides: [Int] {
        let shorter = Int(min(canvasSize.width, canvasSize.height))
        return Self.shortSides.filter { $0 < shorter }
    }

    /// The presets narrower than the picture, plus a width picked in Settings that isn't a preset.
    var availableGIFWidths: [Int] {
        Set(Self.gifWidths + [gifWidth]).filter { $0 > 0 && $0 < Int(canvasSize.width) }.sorted(by: >)
    }

    var availableGIFFrameRates: [Int] {
        Set(Self.gifFrameRates + [gifFPS]).filter { $0 > 0 }.sorted()
    }

    var exportSummary: String {
        switch format {
        case .mp4:
            let size = mp4Size
            return "\(codec.title) · \(quality.title) · " + Dimensions.pixels(size.width, size.height)
        case .gif:
            let size = gifSize
            return "\(gifFPS) fps · " + Dimensions.pixels(size.width, size.height)
        }
    }

    /// Nothing to change: Save and Copy can hand over the recording itself.
    private var isUnchanged: Bool {
        !backdrop.enabled && format == .mp4 && trim.isFullLength() && mp4Size == (Int(pixelSize.width), Int(pixelSize.height)) && codec == sourceCodec
            && quality == .high && (!hasAudio || (!isMuted && volume == 1))
    }

    /// Runs `finished` once the file has been delivered; a failed or cancelled export skips it.
    func export(_ delivery: Delivery, then finished: (() -> Void)? = nil) {
        guard exportProgress == nil else { return }
        pause()
        exportProgress = 0
        exportTask = Task {
            defer {
                exportProgress = nil
                exportTask = nil
            }
            do {
                let file = try await render()
                try deliver(file, delivery)
                finished?()
            } catch is CancellationError {
                Logger.pellicle.info("Video export cancelled")
            } catch {
                Logger.pellicle.error("Video export failed: \(error.localizedDescription, privacy: .public)")
                HUD.show("Couldn't export the video", symbol: "exclamationmark.triangle")
            }
        }
    }

    func cancelExport() {
        exportTask?.cancel()
    }

    private func render() async throws -> URL {
        if isUnchanged { return url }
        let folder = OutputService.shared.cacheDirectory.appendingPathComponent("Exports/\(UUID().uuidString)", isDirectory: true)
        let name = OutputService.shared.baseName(for: Capture(kind: .video(url, gifURL: nil), createdAt: createdAt))
        let destination = folder.appendingPathComponent(name).appendingPathExtension(format.fileExtension)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try await write(to: destination)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return destination
    }

    /// Deletes a rendered export's folder; the recording itself, handed over unchanged, stays.
    private func removeRender(_ file: URL) {
        guard file != url else { return }
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    private func write(to destination: URL) async throws {
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in
                guard let self, let current = self.exportProgress, value > current else { return }
                self.exportProgress = value
            }
        }
        switch format {
        case .mp4:
            let size = mp4Size
            let settings = VideoExportSettings(
                range: trim.start...trim.end, codec: codec.avCodec, width: size.width, height: size.height, frameRate: frameRate,
                bitRate: ExportSizing.bitRate(width: size.width, height: size.height, frameRate: min(frameRate, 60), bitsPerPixel: quality.bitsPerPixel(hevc: codec == .hevc)),
                includeAudio: hasAudio && !isMuted && volume > 0, volume: volume,
                pipeline: await pipeline(outputSize: CGSize(width: size.width, height: size.height))
            )
            try await VideoExporter.exportMP4(from: url, to: destination, settings: settings, progress: report)
        case .gif:
            let size = gifSize
            try await GIFConverter.convert(
                video: url, to: destination, fps: gifFPS, maxWidth: gifWidth, range: trim.start...trim.end,
                pipeline: await pipeline(outputSize: CGSize(width: size.width, height: size.height)), progress: report
            )
        }
    }

    private func deliver(_ file: URL, _ delivery: Delivery) throws {
        let capture = Capture(kind: .video(url, gifURL: format == .gif ? file : nil), createdAt: createdAt)
        let exported = format == .gif ? capture : Capture(kind: .video(file, gifURL: nil), createdAt: createdAt)
        switch delivery {
        case .save:
            let saved = try OutputService.shared.save(exported)
            removeRender(file)
            HUD.show("Saved to \(saved.deletingLastPathComponent().lastPathComponent)", symbol: "checkmark.circle")
        case .saveAs(let destination):
            try? FileManager.default.removeItem(at: destination)
            try OutputService.shared.save(exported, to: destination)
            removeRender(file)
            HUD.show("Saved", symbol: "checkmark.circle")
        case .copy:
            // The clipboard holds the file's URL, so the render stays until the cache is cleared.
            OutputService.shared.copy(exported)
            HUD.show("Copied to clipboard", symbol: "doc.on.clipboard")
        }
    }

    #if DEBUG
    func debugShowExportProgress(_ value: Double) {
        exportProgress = value
    }

    func debugExport(to out: URL) async -> Bool {
        do {
            let file = try await render()
            try? FileManager.default.removeItem(at: out)
            try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: file, to: out)
            removeRender(file)
            return true
        } catch {
            Logger.pellicle.error("debug export failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
    #endif
}
