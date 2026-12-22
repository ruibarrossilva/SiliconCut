import Foundation
import AVFoundation
import CoreVideo
import Metal
import os

/// Descriptor for discovered macOS cameras, Continuity Cameras, and UVC/HDMI capture cards.
public struct CaptureDeviceDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let manufacturer: String
    public let isExternal: Bool

    public init(id: String, name: String, manufacturer: String, isExternal: Bool) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.isExternal = isExternal
    }
}

/// Zero-copy AVFoundation camera and HDMI capture card source delivering NV12/BGRA CVPixelBuffers.
public final class CameraCaptureSource: NSObject, VideoSource, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    public let inputID: UUID
    private let preferredDeviceID: String

    private let session = AVCaptureSession()
    private let captureQueue = DispatchQueue(label: "com.siliconcut.camera.capture", qos: .userInteractive)
    private let bufferLock = OSAllocatedUnfairLock<CVPixelBuffer?>(initialState: nil)
    public private(set) var isRunning: Bool = false

    public init(inputID: UUID, preferredDeviceID: String = "") {
        self.inputID = inputID
        self.preferredDeviceID = preferredDeviceID
        super.init()
    }

    /// Discovers all connected built-in, Continuity, and external UVC/HDMI capture devices.
    public static func availableDevices() -> [CaptureDeviceDescriptor] {
        var deviceTypes: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(macOS 14.0, *) {
            deviceTypes.append(.external)
            deviceTypes.append(.continuityCamera)
        }
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .video,
            position: .unspecified
        )
        return discovery.devices.map { dev in
            CaptureDeviceDescriptor(
                id: dev.uniqueID,
                name: dev.localizedName,
                manufacturer: dev.manufacturer,
                isExternal: dev.deviceType == .external
            )
        }
    }

    public func start() async {
        guard !isRunning else { return }

        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            print("[CameraCaptureSource] Camera permission not yet granted; waiting for user activation.")
            return
        }

        captureQueue.async { [weak self] in
            self?.configureAndStartSession()
        }
    }

    public static func requestCameraPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        default:
            return false
        }
    }

    public func stop() async {
        isRunning = false
        captureQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            self.bufferLock.withLock { $0 = nil }
        }
    }

    private func requestCameraAuthorization() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        default:
            return false
        }
    }

    private func configureAndStartSession() {
        session.beginConfiguration()
        session.sessionPreset = .hd1920x1080

        for input in session.inputs { session.removeInput(input) }
        for output in session.outputs { session.removeOutput(output) }

        let targetDevice: AVCaptureDevice?
        if !preferredDeviceID.isEmpty, preferredDeviceID != "default-camera",
           let exact = AVCaptureDevice(uniqueID: preferredDeviceID) {
            targetDevice = exact
        } else {
            targetDevice = AVCaptureDevice.default(for: .video)
        }

        guard let device = targetDevice,
              let deviceInput = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(deviceInput) else {
            session.commitConfiguration()
            return
        }

        session.addInput(deviceInput)

        let videoOutput = AVCaptureVideoDataOutput()
        videoOutput.alwaysDiscardsLateVideoFrames = true
        // NV12 bi-planar is native to Apple Silicon ISP & UVC capture cards for minimal memory bandwidth
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        videoOutput.setSampleBufferDelegate(self, queue: captureQueue)

        if session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
        }

        session.commitConfiguration()
        session.startRunning()
        isRunning = true
    }

    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        bufferLock.withLock { $0 = pb }
    }

    public func latestTexture(compositor: MetalCompositor, commandBuffer: MTLCommandBuffer) -> MTLTexture? {
        guard let pb = bufferLock.withLock({ $0 }) else { return nil }
        return compositor.makeTexture(from: pb, commandBuffer: commandBuffer)
    }
}
