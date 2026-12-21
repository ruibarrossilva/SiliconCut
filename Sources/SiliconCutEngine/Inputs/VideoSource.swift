import Foundation
import Metal
import MetalKit
import CoreVideo
import AppKit
import os
import SiliconCutCore

/// Unified protocol for all real-time video/graphic inputs feeding the MetalCompositor.
public protocol VideoSource: AnyObject, Sendable {
    var inputID: UUID { get }
    var isRunning: Bool { get }
    func start() async
    func stop() async
    func latestTexture(compositor: MetalCompositor, commandBuffer: MTLCommandBuffer) -> MTLTexture?
}

/// Static image source (PNG/JPG/TIFF with alpha transparency support for logos & frames).
public final class ImageVideoSource: VideoSource, @unchecked Sendable {
    public let inputID: UUID
    private let fileURL: URL
    private let textureLock = OSAllocatedUnfairLock<MTLTexture?>(initialState: nil)
    public private(set) var isRunning: Bool = false

    public init(inputID: UUID, filePath: String) {
        self.inputID = inputID
        self.fileURL = URL(fileURLWithPath: (filePath as NSString).expandingTildeInPath)
    }

    public func start() async {
        isRunning = true
    }

    public func stop() async {
        isRunning = false
        textureLock.withLock { $0 = nil }
    }

    public func latestTexture(compositor: MetalCompositor, commandBuffer: MTLCommandBuffer) -> MTLTexture? {
        if let cached = textureLock.withLock({ $0 }) {
            return cached
        }
        let loader = MTKTextureLoader(device: compositor.device)
        let options: [MTKTextureLoader.Option: Any] = [
            .SRGB: false,
            .origin: MTKTextureLoader.Origin.topLeft
        ]
        if let tex = try? loader.newTexture(URL: fileURL, options: options) {
            textureLock.withLock { $0 = tex }
            return tex
        }
        return nil
    }
}

/// Manages lifecycle and real-time texture lookup for all active VideoInput sources.
public final class SourceManager: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<[UUID: any VideoSource]>(initialState: [:])
    private let device: MTLDevice

    public init(device: MTLDevice) {
        self.device = device
    }

    public func register(input: VideoInput) {
        let source: (any VideoSource)?
        switch input.kind {
        case .camera, .captureCard:
            source = CameraCaptureSource(inputID: input.id, preferredDeviceID: input.sourceIdentifier)
        case .mediaFile, .networkStream:
            source = MediaPlayerSource(inputID: input.id, sourceString: input.sourceIdentifier)
        case .screenCapture:
            source = ScreenCaptureSource(inputID: input.id, displayIdentifier: input.sourceIdentifier)
        case .image:
            source = ImageVideoSource(inputID: input.id, filePath: input.sourceIdentifier)
        case .title:
            source = TitleGeneratorSource(
                inputID: input.id,
                device: device,
                configuration: input.titleConfig ?? TitleConfiguration()
            )
        case .colorBars, .colorMatte:
            source = nil // Rendered procedurally on GPU inside MetalCompositor
        }

        guard let source else { return }
        lock.withLock { $0[input.id] = source }
        Task { await source.start() }
    }

    public func update(input: VideoInput) {
        let existing = lock.withLock { $0[input.id] }
        if let titleSrc = existing as? TitleGeneratorSource, let cfg = input.titleConfig {
            titleSrc.update(configuration: cfg)
        }
        if let mediaSrc = existing as? MediaPlayerSource, let state = input.mediaState {
            mediaSrc.apply(playbackState: state)
        }
    }

    public func unregister(inputID: UUID) {
        let removed = lock.withLock { $0.removeValue(forKey: inputID) }
        if let removed {
            Task { await removed.stop() }
        }
    }

    public func stopAll() {
        let all = lock.withLock { dict -> [any VideoSource] in
            let values = Array(dict.values)
            dict.removeAll()
            return values
        }
        Task {
            for src in all {
                await src.stop()
            }
        }
    }

    public func mediaSource(for inputID: UUID) -> MediaPlayerSource? {
        lock.withLock { $0[inputID] as? MediaPlayerSource }
    }

    public func texture(for inputID: UUID, compositor: MetalCompositor, commandBuffer: MTLCommandBuffer) -> MTLTexture? {
        let src = lock.withLock { $0[inputID] }
        return src?.latestTexture(compositor: compositor, commandBuffer: commandBuffer)
    }
}
