import Foundation
import VideoToolbox
import CoreVideo
import CoreMedia
import os
import SiliconCutCore

/// Apple Silicon Media Engine hardware video encoder via VideoToolbox (`VTCompressionSession`).
/// Supports ultra-low-latency H.264, HEVC, and Apple ProRes 422 directly from IOSurface CVPixelBuffers.
public final class HardwareEncoder: @unchecked Sendable {
    private var session: VTCompressionSession?
    private let lock = OSAllocatedUnfairLock<Bool>(initialState: false)

    /// Delivered with every encoded CMSampleBuffer (for RTMP streaming or custom muxers).
    public var onEncodedSampleBuffer: ((CMSampleBuffer, Bool) -> Void)?

    public init() {}

    deinit {
        invalidate()
    }

    public func configure(
        width: Int,
        height: Int,
        frameRate: Double,
        codec: VideoCodec,
        bitrateKbps: Int,
        keyframeIntervalSeconds: Int = 2
    ) throws {
        invalidate()

        let codecType: CMVideoCodecType
        switch codec {
        case .h264: codecType = kCMVideoCodecType_H264
        case .hevc: codecType = kCMVideoCodecType_HEVC
        case .proRes422: codecType = kCMVideoCodecType_AppleProRes422
        case .proRes422HQ: codecType = kCMVideoCodecType_AppleProRes422HQ
        }

        let encoderSpec: [String: Any] = [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: true,
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: false
        ]

        let sourceAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]

        var newSession: VTCompressionSession?
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(width),
            height: Int32(height),
            codecType: codecType,
            encoderSpecification: encoderSpec as CFDictionary,
            imageBufferAttributes: sourceAttrs as CFDictionary,
            compressedDataAllocator: nil,
            outputCallback: HardwareEncoder.compressionCallback,
            refcon: refcon,
            compressionSessionOut: &newSession
        )

        guard status == noErr, let vtSession = newSession else {
            throw NSError(
                domain: "SiliconCut.HardwareEncoder",
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "VTCompressionSessionCreate failed with OSStatus \(status)"]
            )
        }

        // Configure low-latency real-time broadcast encoding
        VTSessionSetProperty(vtSession, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(vtSession, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: frameRate))
        VTSessionSetProperty(vtSession, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)

        let maxKeyInterval = max(1, Int(round(frameRate * Double(keyframeIntervalSeconds))))
        VTSessionSetProperty(vtSession, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: maxKeyInterval))
        VTSessionSetProperty(vtSession, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: keyframeIntervalSeconds))

        if codec == .h264 || codec == .hevc {
            let bitsPerSecond = max(500_000, bitrateKbps * 1000)
            VTSessionSetProperty(vtSession, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitsPerSecond))
            let dataRateLimits: [NSNumber] = [NSNumber(value: bitsPerSecond / 8 * 2), NSNumber(value: 1)]
            VTSessionSetProperty(vtSession, key: kVTCompressionPropertyKey_DataRateLimits, value: dataRateLimits as CFArray)
        }

        if codec == .h264 {
            VTSessionSetProperty(vtSession, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        } else if codec == .hevc {
            VTSessionSetProperty(vtSession, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_HEVC_Main_AutoLevel)
        }

        VTCompressionSessionPrepareToEncodeFrames(vtSession)
        self.session = vtSession
        lock.withLock { $0 = true }
    }

    public func encode(pixelBuffer: CVPixelBuffer, presentationTime: CMTime, duration: CMTime = .invalid) {
        guard lock.withLock({ $0 }), let vtSession = session else { return }
        var flags: VTEncodeInfoFlags = []
        VTCompressionSessionEncodeFrame(
            vtSession,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: presentationTime,
            duration: duration,
            frameProperties: nil,
            sourceFrameRefcon: nil,
            infoFlagsOut: &flags
        )
    }

    public func invalidate() {
        lock.withLock { $0 = false }
        if let vtSession = session {
            VTCompressionSessionCompleteFrames(vtSession, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(vtSession)
            session = nil
        }
    }

    private static let compressionCallback: VTCompressionOutputCallback = { refcon, _, status, _, sampleBuffer in
        guard status == noErr, let refcon, let sampleBuffer else { return }
        let encoder = Unmanaged<HardwareEncoder>.fromOpaque(refcon).takeUnretainedValue()

        var isKeyframe = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
           let first = attachments.first,
           let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool {
            isKeyframe = !notSync
        }

        encoder.onEncodedSampleBuffer?(sampleBuffer, isKeyframe)
    }
}
