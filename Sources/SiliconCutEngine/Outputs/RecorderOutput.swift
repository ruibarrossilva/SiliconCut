import Foundation
import AVFoundation
import CoreVideo
import CoreMedia
import os
import SiliconCutCore

/// Hardware-accelerated local ISO/Program recorder backed by AVAssetWriter + Apple Media Engine.
/// Records directly from Metal's IOSurface CVPixelBuffers into H.264, HEVC, or Apple ProRes 422.
public final class RecorderOutput: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.siliconcut.recorder", qos: .utility)
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var pixelAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var audioInput: AVAssetWriterInput?

    private var currentFileURL: URL?
    private var sessionStarted = false
    private var startDate: Date?
    public private(set) var isRecording: Bool = false

    public init() {}

    public func start(config: RecordingConfig, resolution: VideoResolution, frameRate: FrameRate) throws -> URL {
        let dirPath = (config.directoryPath as NSString).expandingTildeInPath
        let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let filename = "\(config.filePrefix)_\(formatter.string(from: Date())).\(config.containerExtension)"
        let fileURL = dirURL.appendingPathComponent(filename)

        let fileType: AVFileType = (config.containerExtension == "mov") ? .mov : .mp4
        let writer = try AVAssetWriter(outputURL: fileURL, fileType: fileType)

        let videoCodecKey: AVVideoCodecType
        switch config.codec {
        case .h264: videoCodecKey = .h264
        case .hevc: videoCodecKey = .hevc
        case .proRes422: videoCodecKey = .proRes422
        case .proRes422HQ: videoCodecKey = .proRes422HQ
        }

        var videoSettings: [String: Any] = [
            AVVideoCodecKey: videoCodecKey,
            AVVideoWidthKey: resolution.width,
            AVVideoHeightKey: resolution.height
        ]

        if config.codec == .h264 || config.codec == .hevc {
            videoSettings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: max(2_000_000, config.bitrateMbps * 1_000_000),
                AVVideoExpectedSourceFrameRateKey: frameRate.rawValue,
                AVVideoMaxKeyFrameIntervalKey: Int(frameRate.rawValue * 2)
            ]
        }

        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = true

        let adaptorAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: resolution.width,
            kCVPixelBufferHeightKey as String: resolution.height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vInput,
            sourcePixelBufferAttributes: adaptorAttrs
        )

        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: 2,
            AVSampleRateKey: 48_000,
            AVEncoderBitRateKey: 192_000
        ]
        let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        aInput.expectsMediaDataInRealTime = true

        if writer.canAdd(vInput) { writer.add(vInput) }
        if writer.canAdd(aInput) { writer.add(aInput) }

        writer.startWriting()

        queue.sync {
            self.assetWriter = writer
            self.videoInput = vInput
            self.pixelAdaptor = adaptor
            self.audioInput = aInput
            self.currentFileURL = fileURL
            self.sessionStarted = false
            self.startDate = Date()
            self.isRecording = true
        }

        return fileURL
    }

    public func appendVideo(pixelBuffer: CVPixelBuffer, presentationTime: CMTime) {
        guard isRecording else { return }
        queue.async { [weak self] in
            guard let self,
                  let writer = self.assetWriter,
                  let vInput = self.videoInput,
                  let adaptor = self.pixelAdaptor,
                  writer.status == .writing else { return }

            if !self.sessionStarted {
                writer.startSession(atSourceTime: presentationTime)
                self.sessionStarted = true
            }

            if vInput.isReadyForMoreMediaData {
                adaptor.append(pixelBuffer, withPresentationTime: presentationTime)
            }
        }
    }

    public func stop() async -> URL? {
        guard isRecording else { return nil }
        isRecording = false

        return await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self, let writer = self.assetWriter else {
                    continuation.resume(returning: nil)
                    return
                }
                let url = self.currentFileURL
                self.videoInput?.markAsFinished()
                self.audioInput?.markAsFinished()

                writer.finishWriting {
                    self.assetWriter = nil
                    self.videoInput = nil
                    self.pixelAdaptor = nil
                    self.audioInput = nil
                    self.sessionStarted = false
                    self.startDate = nil
                    continuation.resume(returning: url)
                }
            }
        }
    }

    public func currentStats() -> (durationSeconds: Double, fileSizeMB: Double) {
        guard isRecording, let start = startDate else { return (0, 0) }
        let duration = Date().timeIntervalSince(start)
        var sizeMB = 0.0
        if let url = currentFileURL,
           let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let bytes = attrs[.size] as? NSNumber {
            sizeMB = bytes.doubleValue / (1024.0 * 1024.0)
        }
        return (duration, sizeMB)
    }
}
