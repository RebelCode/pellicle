import AVFoundation
import OSLog
import Recording
import ScreenCaptureKit

/// Writes the frames and audio an SCStream delivers into one movie file. Every timestamp goes through a
/// PauseTimeline, so a paused stretch is cut out: the file plays straight through, with no gap and no
/// frame captured during the pause. Everything below runs on `queue`, which is also the stream's
/// sample handler queue. The movie is written in fragments a second long, so a file cut off by a crash still
/// plays up to its last fragment and can be recovered at the next launch.
nonisolated final class StreamRecorder: NSObject, SCStreamOutput, @unchecked Sendable {
    struct Options: Sendable {
        var width: Int
        var height: Int
        var fps: Int
        var codec: AVVideoCodecType
        var systemAudio: Bool
        var microphone: Bool
        /// Mixes every audio source down to one channel.
        var mono = false
        /// The microphone's own channel count, kept when mono is off; at most two.
        var microphoneChannels = 1
    }

    enum AudioOutcome: String {
        case written, outsideRecording, overlapping, notReady, failed
    }

    static let fragmentInterval = CMTime(value: 1, timescale: 1)

    let queue = DispatchQueue(label: "com.rebelcode.pellicle.recorder", qos: .userInitiated)
    private let options: Options
    /// Peak microphone level from 0 to 1, about twenty times a second, on the main actor.
    private let onLevel: (@MainActor @Sendable (Float) -> Void)?

    private var url: URL
    private var writer: AVAssetWriter
    private var video: AVAssetWriterInput
    private var systemAudio: AVAssetWriterInput?
    private var microphone: AVAssetWriterInput?
    private var timeline = PauseTimeline()
    /// While true nothing is written; set between a restart and the moment recording picks up again.
    private var holding = false
    private var lastVideoTime: CMTime?
    private var lastFrame: CMSampleBuffer?
    private var audioEnds: [ObjectIdentifier: AudioTrackEnd] = [:]
    private var lastLevelReport = CMTime.zero
    private var monoFormats: [Float64: CMAudioFormatDescription] = [:]
    #if DEBUG
    private(set) var debugWrittenFrames = 0
    private(set) var debugDroppedInPause = 0
    /// Per audio track: how many buffers ended each way, and how far their stamps sat from the end of the one before.
    struct AudioCounts {
        var outcomes: [AudioOutcome: Int] = [:]
        var earliest = 0.0
        var latest = 0.0
    }
    private var debugAudio: [ObjectIdentifier: AudioCounts] = [:]
    func debugAudioCounts() -> (system: AudioCounts?, microphone: AudioCounts?) {
        queue.sync { (systemAudio.flatMap { debugAudio[ObjectIdentifier($0)] }, microphone.flatMap { debugAudio[ObjectIdentifier($0)] }) }
    }
    /// Writers left open by debugAbandon, kept alive so nothing closes their files.
    nonisolated(unsafe) private static var abandoned: [AVAssetWriter] = []

    func debugAbandon() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                Self.abandoned.append(self.writer)
                self.holding = true
                continuation.resume()
            }
        }
    }

    func debugChannelCounts() -> (system: Int?, microphone: Int?) {
        func channels(_ input: AVAssetWriterInput?) -> Int? { (input?.outputSettings?[AVNumberOfChannelsKey] as? Int) }
        return (channels(systemAudio), channels(microphone))
    }
    #endif

    init(url: URL, options: Options, onLevel: (@MainActor @Sendable (Float) -> Void)?) throws {
        self.url = url
        self.options = options
        self.onLevel = onLevel
        (writer, video, systemAudio, microphone) = try Self.makeWriter(url: url, options: options)
    }

    private static func makeWriter(url: URL, options: Options) throws -> (AVAssetWriter, AVAssetWriterInput, AVAssetWriterInput?, AVAssetWriterInput?) {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        // A fragmented movie is already laid out for streaming, so there's no rewrite pass at the end either.
        writer.movieFragmentInterval = fragmentInterval
        let pixels = Double(options.width * options.height * options.fps)
        let bitRate = max(2_000_000, pixels * (options.codec == .hevc ? 0.05 : 0.08))
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitRate,
            AVVideoExpectedSourceFrameRateKey: options.fps,
            AVVideoMaxKeyFrameIntervalKey: options.fps * 2,
            AVVideoAllowFrameReorderingKey: false,
        ]
        if options.codec == .h264 { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: options.codec,
            AVVideoWidthKey: options.width,
            AVVideoHeightKey: options.height,
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        video.expectsMediaDataInRealTime = true
        writer.add(video)
        func audioInput(channels: Int) -> AVAssetWriterInput {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: channels == 1 ? 96_000 : 160_000,
            ])
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            return input
        }
        let systemAudio = options.systemAudio ? audioInput(channels: options.mono ? 1 : 2) : nil
        let microphone = options.microphone ? audioInput(channels: options.mono ? 1 : min(max(options.microphoneChannels, 1), 2)) : nil
        guard writer.startWriting() else { throw writer.error ?? RecordingError.emptyFile }
        writer.startSession(atSourceTime: .zero)
        return (writer, video, systemAudio, microphone)
    }

    static func now() -> CMTime {
        CMClockGetTime(CMClockGetHostTimeClock())
    }

    /// The pauses so far, for placing other things logged on the host clock onto the recording.
    func timeline() async -> PauseTimeline {
        await withCheckedContinuation { (continuation: CheckedContinuation<PauseTimeline, Never>) in
            queue.async { continuation.resume(returning: self.timeline) }
        }
    }

    func pause(at time: CMTime) {
        queue.async { self.timeline.pause(at: time) }
    }

    func resume(at time: CMTime) {
        queue.async { self.timeline.resume(at: time) }
    }

    /// Throws away the file so far and holds until begin(at:); the stream keeps running meanwhile.
    func restart() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                self.writer.cancelWriting()
                do {
                    (self.writer, self.video, self.systemAudio, self.microphone) = try Self.makeWriter(url: self.url, options: self.options)
                    self.holding = true
                    self.timeline = PauseTimeline()
                    self.lastVideoTime = nil
                    self.audioEnds = [:]
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Picks up after a restart at this stream time, opening on the last frame seen so a still screen
    /// doesn't start black.
    func begin(at time: CMTime) {
        queue.async {
            self.holding = false
            self.timeline.begin(at: time)
            if let frame = self.lastFrame { self.appendVideo(frame, at: .zero) }
        }
    }

    /// Closes the file at this stream time. Call after the stream has stopped; returns the file, or nil
    /// when no frame was written.
    func finish(at time: CMTime) async -> URL? {
        await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            queue.async {
                guard self.lastVideoTime != nil, self.writer.status == .writing else {
                    self.writer.cancelWriting()
                    try? FileManager.default.removeItem(at: self.url)
                    continuation.resume(returning: nil)
                    return
                }
                let frame = CMTime(value: 1, timescale: CMTimeScale(self.options.fps))
                let end = CMTimeMaximum(self.timeline.duration(at: time), (self.lastVideoTime ?? .zero) + frame)
                // A still screen sends no new frames, and with the pointer drawn in afterwards a moving pointer doesn't
                // either. Repeating the last frame just before the end keeps the file running to the stop, not the last change.
                // Two copies a frame apart: a fragmented movie times its last sample by the gap before it, so a
                // single copy after a long still stretch would run the file past the stop by that whole gap.
                if let lastFrame = self.lastFrame, let last = self.lastVideoTime {
                    for at in [end - frame - frame, end - frame] where at > last { self.appendVideo(lastFrame, at: at) }
                }
                self.writer.endSession(atSourceTime: end)
                self.video.markAsFinished()
                self.systemAudio?.markAsFinished()
                self.microphone?.markAsFinished()
                nonisolated(unsafe) let writer = self.writer
                let url = self.url
                writer.finishWriting {
                    if writer.status != .completed {
                        Logger.pellicle.error("Writing the recording failed: \(writer.error?.localizedDescription ?? "unknown", privacy: .public)")
                    }
                    continuation.resume(returning: writer.status == .completed ? url : nil)
                }
            }
        }
    }

    func cancel() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.writer.cancelWriting()
                try? FileManager.default.removeItem(at: self.url)
                continuation.resume()
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        switch type {
        case .screen:
            guard Self.isCompleteFrame(sampleBuffer) else { return }
            lastFrame = sampleBuffer
            guard !holding else { return }
            let time = sampleBuffer.presentationTimeStamp
            timeline.begin(at: time)
            guard let mapped = timeline.map(time) else {
                #if DEBUG
                if timeline.isPaused { debugDroppedInPause += 1 }
                #endif
                return
            }
            appendVideo(sampleBuffer, at: mapped)
        case .audio:
            if let systemAudio { appendAudio(sampleBuffer, to: systemAudio) }
        case .microphone:
            reportLevel(sampleBuffer)
            if let microphone { appendAudio(sampleBuffer, to: microphone) }
        @unknown default:
            break
        }
    }

    private func appendVideo(_ sampleBuffer: CMSampleBuffer, at time: CMTime) {
        if let lastVideoTime, time <= lastVideoTime { return }
        guard video.isReadyForMoreMediaData, let retimed = Self.retimed(sampleBuffer, by: time - sampleBuffer.presentationTimeStamp) else { return }
        if video.append(retimed) {
            lastVideoTime = time
            #if DEBUG
            debugWrittenFrames += 1
            #endif
        } else if let error = writer.error {
            Logger.pellicle.error("Video append failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func appendAudio(_ sampleBuffer: CMSampleBuffer, to input: AVAssetWriterInput) {
        let outcome = writeAudio(sampleBuffer, to: input)
        #if DEBUG
        debugAudio[ObjectIdentifier(input), default: AudioCounts()].outcomes[outcome, default: 0] += 1
        #endif
    }

    /// Audio only starts once the first frame has started the timeline. AudioTrackEnd keeps the track unbroken from there.
    private func writeAudio(_ sampleBuffer: CMSampleBuffer, to input: AVAssetWriterInput) -> AudioOutcome {
        guard !holding, lastVideoTime != nil, let mapped = timeline.map(sampleBuffer.presentationTimeStamp) else { return .outsideRecording }
        guard let sampleBuffer = options.mono ? monoBuffer(sampleBuffer) : sampleBuffer else { return .failed }
        let key = ObjectIdentifier(input)
        #if DEBUG
        if let end = audioEnds[key]?.time {
            let gap = (mapped - end).seconds
            debugAudio[key, default: AudioCounts()].earliest = min(debugAudio[key]?.earliest ?? 0, gap)
            debugAudio[key, default: AudioCounts()].latest = max(debugAudio[key]?.latest ?? 0, gap)
        }
        #endif
        guard let placement = audioEnds[key, default: AudioTrackEnd()].place(mapped, duration: sampleBuffer.duration) else { return .overlapping }
        if placement.silence > .zero, !writeSilence(placement.silence, before: placement.time, like: sampleBuffer, to: input) { return .notReady }
        guard input.isReadyForMoreMediaData else { return .notReady }
        guard let retimed = Self.retimed(sampleBuffer, by: placement.time - sampleBuffer.presentationTimeStamp), input.append(retimed) else { return .failed }
        audioEnds[key, default: AudioTrackEnd()].advance(to: placement.time + sampleBuffer.duration)
        return .written
    }

    /// Fills a hole up to `end` a second at a time. When the writer can't take it all, the next buffer picks up the rest.
    private func writeSilence(_ length: CMTime, before end: CMTime, like sampleBuffer: CMSampleBuffer, to input: AVAssetWriterInput) -> Bool {
        guard let rate = sampleBuffer.formatDescription?.audioStreamBasicDescription?.mSampleRate else { return false }
        var start = end - length
        while start < end {
            let samples = Int((min((end - start).seconds, 1) * rate).rounded())
            guard samples > 0 else { break }
            guard input.isReadyForMoreMediaData, let silence = Self.silence(samples: samples, at: start, like: sampleBuffer), input.append(silence) else { return false }
            start = start + silence.duration
            audioEnds[ObjectIdentifier(input), default: AudioTrackEnd()].advance(to: start)
        }
        return true
    }

    private static func silence(samples: Int, at time: CMTime, like sampleBuffer: CMSampleBuffer) -> CMSampleBuffer? {
        guard let description = sampleBuffer.formatDescription, let format = description.audioStreamBasicDescription else { return nil }
        let planes = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? Int(format.mChannelsPerFrame) : 1
        let length = samples * Int(format.mBytesPerFrame) * planes
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block, CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: length) == noErr else { return nil }
        var result: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: description, sampleCount: samples,
            presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &result
        )
        return result
    }

    private static func isCompleteFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return false }
        return status == .complete && sampleBuffer.imageBuffer != nil
    }

    private static func retimed(_ sampleBuffer: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: max(count, 1))
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: timing.count, arrayToFill: &timing, entriesNeededOut: &count) == noErr else { return nil }
        for index in timing.indices {
            timing[index].presentationTimeStamp = timing[index].presentationTimeStamp + offset
            if timing[index].decodeTimeStamp.isValid {
                timing[index].decodeTimeStamp = timing[index].decodeTimeStamp + offset
            }
        }
        var copy: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sampleBuffer, sampleTimingEntryCount: timing.count, sampleTimingArray: &timing, sampleBufferOut: &copy)
        return copy
    }

    /// The buffer folded to one Float32 channel at the same time and rate; a buffer that's already mono is kept.
    private func monoBuffer(_ sampleBuffer: CMSampleBuffer) -> CMSampleBuffer? {
        guard let format = sampleBuffer.formatDescription?.audioStreamBasicDescription else { return nil }
        guard format.mChannelsPerFrame > 1 else { return sampleBuffer }
        let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32
        let isInt16 = format.mFormatFlags & kAudioFormatFlagIsFloat == 0 && format.mBitsPerChannel == 16
        guard isFloat || isInt16 else { return sampleBuffer }
        var channels: [[Float]] = []
        var interleaved: [Float] = []
        try? sampleBuffer.withAudioBufferList { list, _ in
            for buffer in list {
                guard let data = buffer.mData else { continue }
                let samples: [Float] = isFloat
                    ? Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(buffer.mDataByteSize) / 4))
                    : UnsafeBufferPointer(start: data.assumingMemoryBound(to: Int16.self), count: Int(buffer.mDataByteSize) / 2).map { Float($0) / Float(Int16.max) }
                if buffer.mNumberChannels > 1 { interleaved = samples } else { channels.append(samples) }
            }
        }
        let mono = interleaved.isEmpty ? AudioDownmix.mono(planar: channels) : AudioDownmix.mono(interleaved: interleaved, channels: Int(format.mChannelsPerFrame))
        guard !mono.isEmpty, let monoFormat = monoFormat(sampleRate: format.mSampleRate) else { return nil }
        let length = mono.count * 4
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block else { return nil }
        let copied = mono.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: length) }
        guard copied == noErr else { return nil }
        var result: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: monoFormat, sampleCount: mono.count,
            presentationTimeStamp: sampleBuffer.presentationTimeStamp, packetDescriptions: nil, sampleBufferOut: &result
        )
        return result
    }

    private func monoFormat(sampleRate: Float64) -> CMAudioFormatDescription? {
        if let format = monoFormats[sampleRate] { return format }
        var description = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                                       extensions: nil, formatDescriptionOut: &format)
        monoFormats[sampleRate] = format
        return format
    }

    private func reportLevel(_ sampleBuffer: CMSampleBuffer) {
        guard let onLevel else { return }
        let time = sampleBuffer.presentationTimeStamp
        guard (time - lastLevelReport).seconds >= 0.05 || time < lastLevelReport else { return }
        lastLevelReport = time
        let level = Self.peak(of: sampleBuffer)
        Task { @MainActor in onLevel(level) }
    }

    private static func peak(of sampleBuffer: CMSampleBuffer) -> Float {
        guard let format = sampleBuffer.formatDescription?.audioStreamBasicDescription else { return 0 }
        var peak: Float = 0
        try? sampleBuffer.withAudioBufferList { list, _ in
            for buffer in list {
                guard let data = buffer.mData else { continue }
                if format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 {
                    let samples = data.assumingMemoryBound(to: Float.self)
                    for index in 0..<Int(buffer.mDataByteSize) / 4 { peak = max(peak, abs(samples[index])) }
                } else if format.mBitsPerChannel == 16 {
                    let samples = data.assumingMemoryBound(to: Int16.self)
                    for index in 0..<Int(buffer.mDataByteSize) / 2 { peak = max(peak, abs(Float(samples[index]) / Float(Int16.max))) }
                }
            }
        }
        return min(1, peak)
    }
}
