import AVFoundation
import Foundation
import OSLog

nonisolated struct VideoExportSettings: Sendable {
    var range: ClosedRange<Double>
    var codec: AVVideoCodecType
    var width: Int
    var height: Int
    var frameRate: Double
    var bitRate: Int
    var includeAudio: Bool
    var volume: Float
    /// Per-frame compositing, such as a backdrop; nil scales the recording to width by height and nothing more.
    var pipeline: VideoFramePipeline?
    /// Copies every audio track as it is, channels and all, instead of mixing them to one stereo track at volume.
    var copiesAudio = false
}

enum VideoExporter {
    enum ExportError: LocalizedError {
        case noVideo
        case failed(String?)

        var errorDescription: String? {
            switch self {
            case .noVideo: "The recording has no video track."
            case .failed(let reason): reason ?? "The video couldn't be written."
            }
        }
    }

    /// Re-encodes the trimmed range to an mp4 that starts at zero, scaled, with the audio mixed at the chosen volume.
    /// Cancelling the task stops it and removes the partial file.
    @concurrent
    static func exportMP4(
        from source: URL, to destination: URL, settings: VideoExportSettings,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: source)
        guard let sourceVideo = try await asset.loadTracks(withMediaType: .video).first else { throw ExportError.noVideo }
        let (naturalSize, transform) = try await sourceVideo.load(.naturalSize, .preferredTransform)
        let sourceAudio = settings.includeAudio ? try await asset.loadTracks(withMediaType: .audio) : []

        let range = CMTimeRange(
            start: CMTime(seconds: settings.range.lowerBound, preferredTimescale: 60_000),
            end: CMTime(seconds: settings.range.upperBound, preferredTimescale: 60_000)
        )
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ExportError.noVideo
        }
        try video.insertTimeRange(range, of: sourceVideo, at: .zero)
        var audio: [AVMutableCompositionTrack] = []
        for track in sourceAudio {
            guard let copy = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            try copy.insertTimeRange(range, of: track, at: .zero)
            audio.append(copy)
        }

        let videoComposition: AVMutableVideoComposition
        if let pipeline = settings.pipeline {
            video.preferredTransform = transform
            videoComposition = try await pipeline.composition(for: composition, frameRate: settings.frameRate, timeOffset: settings.range.lowerBound)
        } else {
            videoComposition = scaledComposition(composition, track: video, naturalSize: naturalSize, transform: transform, settings: settings)
        }

        let reader = try AVAssetReader(asset: composition)
        let videoOutput = AVAssetReaderVideoCompositionOutput(videoTracks: [video], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        videoOutput.videoComposition = videoComposition
        videoOutput.alwaysCopiesSampleData = false
        reader.add(videoOutput)

        // Each output feeds the writer input at the same index.
        var audioOutputs: [AVAssetReaderOutput] = []
        var audioFormats: [CMFormatDescription?] = []
        if settings.copiesAudio {
            for (track, source) in zip(audio, sourceAudio) {
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
                output.alwaysCopiesSampleData = false
                reader.add(output)
                audioOutputs.append(output)
                audioFormats.append(try await source.load(.formatDescriptions).first)
            }
        } else if !audio.isEmpty {
            let output = AVAssetReaderAudioMixOutput(audioTracks: audio, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
            ])
            let mix = AVMutableAudioMix()
            mix.inputParameters = audio.map { track in
                let parameters = AVMutableAudioMixInputParameters(track: track)
                parameters.setVolume(settings.volume, at: .zero)
                return parameters
            }
            output.audioMix = mix
            output.alwaysCopiesSampleData = false
            reader.add(output)
            audioOutputs = [output]
        }

        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: settings.bitRate,
            AVVideoExpectedSourceFrameRateKey: settings.frameRate,
            AVVideoMaxKeyFrameIntervalKey: Int(settings.frameRate * 2),
        ]
        if settings.codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        var output: [String: Any] = [
            AVVideoCodecKey: settings.codec,
            AVVideoWidthKey: settings.width,
            AVVideoHeightKey: settings.height,
            AVVideoCompressionPropertiesKey: compression,
        ]
        if settings.pipeline != nil {
            output[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ]
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: output)
        videoInput.expectsMediaDataInRealTime = false
        writer.add(videoInput)

        var audioInputs: [AVAssetWriterInput] = []
        if settings.copiesAudio {
            for format in audioFormats {
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: format)
                input.expectsMediaDataInRealTime = false
                writer.add(input)
                audioInputs.append(input)
            }
        } else if !audioOutputs.isEmpty {
            var layout = AudioChannelLayout()
            layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 160_000,
                AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
            ])
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            audioInputs = [input]
        }

        guard reader.startReading() else { throw ExportError.failed(reader.error?.localizedDescription) }
        guard writer.startWriting() else { throw ExportError.failed(writer.error?.localizedDescription) }
        writer.startSession(atSourceTime: .zero)

        let total = max(composition.duration.seconds, 0.001)
        var videoDone = false
        var audioDone = audioOutputs.map { _ in false }
        var reported = 0.0
        do {
            while !videoDone || audioDone.contains(false) {
                try Task.checkCancellation()
                var moved = false
                if !videoDone && videoInput.isReadyForMoreMediaData {
                    if let sample = videoOutput.copyNextSampleBuffer() {
                        guard videoInput.append(sample) else { throw ExportError.failed(writer.error?.localizedDescription) }
                        let done = min(1, CMSampleBufferGetPresentationTimeStamp(sample).seconds / total)
                        if done - reported >= 0.01 {
                            reported = done
                            progress(done)
                        }
                    } else {
                        videoInput.markAsFinished()
                        videoDone = true
                    }
                    moved = true
                }
                for index in audioOutputs.indices where !audioDone[index] && audioInputs[index].isReadyForMoreMediaData {
                    if let sample = audioOutputs[index].copyNextSampleBuffer() {
                        guard audioInputs[index].append(sample) else { throw ExportError.failed(writer.error?.localizedDescription) }
                    } else {
                        audioInputs[index].markAsFinished()
                        audioDone[index] = true
                    }
                    moved = true
                }
                if !moved { try await Task.sleep(for: .milliseconds(2)) }
            }
            if reader.status == .failed { throw ExportError.failed(reader.error?.localizedDescription) }
            await writer.finishWriting()
            guard writer.status == .completed else { throw ExportError.failed(writer.error?.localizedDescription) }
        } catch {
            reader.cancelReading()
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        progress(1)
        Logger.pellicle.info("Video exported \(destination.path, privacy: .private) \(settings.width)x\(settings.height)")
    }

    /// Upright and scaled to the export size, nothing else.
    private nonisolated static func scaledComposition(
        _ composition: AVComposition, track: AVCompositionTrack, naturalSize: CGSize, transform: CGAffineTransform, settings: VideoExportSettings
    ) -> AVMutableVideoComposition {
        let oriented = CGRect(origin: .zero, size: naturalSize).applying(transform).standardized
        let renderSize = CGSize(width: settings.width, height: settings.height)
        let scale = CGAffineTransform(scaleX: renderSize.width / oriented.width, y: renderSize.height / oriented.height)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(transform.concatenating(CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY)).concatenating(scale), at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: composition.duration)
        instruction.layerInstructions = [layer]
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, settings.frameRate.rounded())))
        videoComposition.instructions = [instruction]
        return videoComposition
    }
}
