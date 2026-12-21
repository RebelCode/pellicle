import AVFoundation
import CoreGraphics
import OSLog
import Recording

/// Writes the camera to a movie of its own while recording, so the editor can move, resize, reshape or hide it later
/// instead of it being part of the picture. Frames are stamped on the host clock with the pauses left out; once the
/// recording stops, start(on:) says where the movie begins on it.
nonisolated final class CameraRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let url: URL
    let queue = DispatchQueue(label: "com.rebelcode.pellicle.camera-recorder")

    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var timeline = PauseTimeline()
    private var lastTime: CMTime?
    /// Each written frame's host time and its time in the movie.
    private var hosts: [Double] = []
    private var times: [Double] = []
    private var failed = false
    private var finished = false
    private var clock: CMClock?
    private var pattern: DispatchSourceTimer?
    /// Frames come faster than real time, so each waits for the encoder instead of being dropped.
    private var offline = false

    init(url: URL) {
        self.url = url
    }

    static func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Pellicle camera \(UUID().uuidString).mp4")
    }

    /// The clock the camera stamps its frames with, so they can be moved onto the host clock.
    func use(clock: CMClock?) {
        queue.async { self.clock = clock }
    }

    func pause(at time: CMTime) {
        queue.async { self.timeline.pause(at: time) }
    }

    func resume(at time: CMTime) {
        queue.async { self.timeline.resume(at: time) }
    }

    /// Throws away what's written so far and holds until begin(at:), as a restarted recording does.
    func restart() {
        queue.sync {
            closeWriter()
            try? FileManager.default.removeItem(at: url)
            timeline = PauseTimeline()
            timeline.pause(at: StreamRecorder.now())
            hosts = []
            times = []
            lastTime = nil
            failed = false
        }
    }

    func begin(at time: CMTime) {
        resume(at: time)
    }

    /// Closes the movie; nil when no frame was written or writing failed.
    func finish() async -> URL? {
        let parts: (AVAssetWriter, AVAssetWriterInput)? = queue.sync {
            stopPattern()
            finished = true
            guard !failed, let writer, let input, !times.isEmpty else { return nil }
            return (writer, input)
        }
        guard let (writer, input) = parts else {
            cancel()
            return nil
        }
        nonisolated(unsafe) let unsafeWriter = writer
        nonisolated(unsafe) let unsafeInput = input
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                unsafeInput.markAsFinished()
                unsafeWriter.finishWriting { continuation.resume() }
            }
        }
        guard writer.status == .completed else {
            Logger.pellicle.error("Writing the camera failed: \(writer.error?.localizedDescription ?? "unknown", privacy: .public)")
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return url
    }

    func cancel() {
        queue.async {
            self.stopPattern()
            self.finished = true
            self.closeWriter()
            try? FileManager.default.removeItem(at: self.url)
        }
    }

    /// Where the movie starts on the recording, from position, which maps a host time onto it or returns nil for a
    /// moment that wasn't recorded. Both leave out the same pauses, so every frame gives the same answer; the middle one is taken.
    func start(on position: (Double) -> Double?) -> Double? {
        let (hosts, times) = queue.sync { (self.hosts, self.times) }
        let offsets = zip(hosts, times).compactMap { host, time in position(host).map { $0 - time } }.sorted()
        guard !offsets.isEmpty else { return nil }
        return (offsets[offsets.count / 2] * 1000).rounded() / 1000
    }

    var frameCount: Int { queue.sync { times.count } }

    // MARK: Frames

    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var stamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if let clock { stamp = CMSyncConvertTime(stamp, from: clock, to: CMClockGetHostTimeClock()) }
        write(pixels, host: stamp)
    }

    /// Writes frame at host time, on queue.
    private func write(_ pixels: CVPixelBuffer, host: CMTime) {
        guard !failed, !finished else { return }
        timeline.begin(at: host)
        guard let time = timeline.map(host), lastTime.map({ time > $0 }) ?? true else { return }
        if writer == nil { open(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels)) }
        guard let writer, let input, let adaptor, writer.status == .writing else { return }
        while offline && !input.isReadyForMoreMediaData && writer.status == .writing { usleep(2000) }
        guard input.isReadyForMoreMediaData else { return }
        if adaptor.append(pixels, withPresentationTime: time) {
            lastTime = time
            hosts.append(host.seconds)
            times.append(time.seconds)
        } else {
            Logger.pellicle.error("Writing a camera frame failed: \(writer.error?.localizedDescription ?? "unknown", privacy: .public)")
            failed = true
        }
    }

    private func open(width: Int, height: Int) {
        do {
            try? FileManager.default.removeItem(at: url)
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let width = width / 2 * 2, height = height / 2 * 2
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(1_500_000, width * height * 3)],
            ])
            input.expectsMediaDataInRealTime = !offline
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
            guard writer.canAdd(input) else { throw CameraError.unavailable }
            writer.add(input)
            guard writer.startWriting() else { throw writer.error ?? CameraError.unavailable }
            writer.startSession(atSourceTime: .zero)
            self.writer = writer
            self.input = input
            self.adaptor = adaptor
        } catch {
            Logger.pellicle.error("Opening the camera movie failed: \(error.localizedDescription, privacy: .public)")
            failed = true
        }
    }

    private func closeWriter() {
        writer?.cancelWriting()
        writer = nil
        input = nil
        adaptor = nil
    }

    // MARK: Test pattern

    #if DEBUG
    /// Writes generated frames at 30 per second in place of a camera: the bubble's warm gradient with a dot
    /// sweeping across its top, so tests can find it without camera access.
    func startTestPattern() {
        queue.async { [weak self] in
            guard let self, pattern == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            let started = StreamRecorder.now().seconds
            timer.schedule(deadline: .now(), repeating: 1.0 / 30)
            timer.setEventHandler { [weak self] in
                guard let self, let frame = Self.patternFrame(seconds: StreamRecorder.now().seconds - started) else { return }
                write(frame, host: StreamRecorder.now())
            }
            timer.resume()
            pattern = timer
        }
    }

    /// Writes seconds of the test pattern to url as fast as the encoder takes it, for tests that need a camera movie.
    static func debugWriteTestPattern(seconds: Double, to url: URL) async -> Bool {
        let recorder = CameraRecorder(url: url)
        recorder.queue.sync {
            recorder.offline = true
            for index in 0..<Int(seconds * 30) {
                guard let frame = patternFrame(seconds: Double(index) / 30) else { continue }
                recorder.write(frame, host: CMTime(value: CMTimeValue(30_000 + index), timescale: 30))
            }
        }
        return await recorder.finish() != nil
    }

    private static func patternFrame(seconds: Double) -> CVPixelBuffer? {
        let width = 480, height = 360
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &buffer) == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        let colors = [CGColor(srgbRed: 0.84, green: 0.14, blue: 0.43, alpha: 1), CGColor(srgbRed: 0.95, green: 0.42, blue: 0.23, alpha: 1)] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(height)), end: CGPoint(x: CGFloat(width), y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        let phase = (1 - cos(seconds / 1.2 * .pi)) / 2
        let side = CGFloat(height) * 0.14
        let center = CGPoint(x: CGFloat(width) * (0.3 + 0.4 * phase), y: CGFloat(height) * 0.78)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fillEllipse(in: CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side))
        return buffer
    }
    #endif

    private func stopPattern() {
        pattern?.cancel()
        pattern = nil
    }
}
