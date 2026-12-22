import Foundation
import CoreGraphics
import ScreenCaptureKit
import CoreMedia
import CoreVideo
import Metal
import os

/// Descriptor for available displays and windows exposed by ScreenCaptureKit.
public struct ScreenTargetDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let width: Int
    public let height: Int
    public let isDisplay: Bool

    public init(id: String, title: String, width: Int, height: Int, isDisplay: Bool) {
        self.id = id
        self.title = title
        self.width = width
        self.height = height
        self.isDisplay = isDisplay
    }
}

/// Ultra-low-latency 60fps Apple Silicon Screen & Window capture built on ScreenCaptureKit.
public final class ScreenCaptureSource: NSObject, VideoSource, SCStreamOutput, @unchecked Sendable {
    public let inputID: UUID
    private let displayIdentifier: String

    private var stream: SCStream?
    private let sampleQueue = DispatchQueue(label: "com.siliconcut.screencapture", qos: .userInteractive)
    private let bufferLock = OSAllocatedUnfairLock<CVPixelBuffer?>(initialState: nil)
    public private(set) var isRunning: Bool = false

    public init(inputID: UUID, displayIdentifier: String = "main-display") {
        self.inputID = inputID
        self.displayIdentifier = displayIdentifier
        super.init()
    }

    public static func availableTargets() async -> [ScreenTargetDescriptor] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else {
            return []
        }
        var results: [ScreenTargetDescriptor] = content.displays.enumerated().map { idx, disp in
            ScreenTargetDescriptor(
                id: "display:\(disp.displayID)",
                title: "Display \(idx + 1) (\(disp.width)x\(disp.height))",
                width: disp.width,
                height: disp.height,
                isDisplay: true
            )
        }
        let windows = content.windows.prefix(15).compactMap { win -> ScreenTargetDescriptor? in
            guard let title = win.title, !title.isEmpty, win.frame.width >= 200 else { return nil }
            let appName = win.owningApplication?.applicationName ?? "App"
            return ScreenTargetDescriptor(
                id: "window:\(win.windowID)",
                title: "\(appName) — \(title)",
                width: Int(win.frame.width),
                height: Int(win.frame.height),
                isDisplay: false
            )
        }
        results.append(contentsOf: windows)
        return results
    }

    public func start() async {
        guard !isRunning else { return }
        // Do not invoke ScreenCaptureKit on startup before permission is granted,
        // otherwise macOS prompts "Quit & Reopen" in a loop on first launch.
        guard CGPreflightScreenCaptureAccess() else {
            print("[ScreenCaptureSource] Screen Recording permission not yet granted; waiting for user activation.")
            return
        }
        await startCaptureInternal()
    }

    /// Explicitly prompts macOS for Screen Recording permission when triggered by the user.
    public static func requestScreenCapturePermission() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        return CGRequestScreenCaptureAccess()
    }

    private func startCaptureInternal() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let filter: SCContentFilter
            var captureWidth = 1920
            var captureHeight = 1080

            if displayIdentifier.hasPrefix("window:"),
               let rawID = UInt32(displayIdentifier.replacingOccurrences(of: "window:", with: "")),
               let win = content.windows.first(where: { $0.windowID == rawID }) {
                filter = SCContentFilter(desktopIndependentWindow: win)
                captureWidth = max(640, Int(win.frame.width * 2))
                captureHeight = max(360, Int(win.frame.height * 2))
            } else {
                let targetDisplay: SCDisplay?
                if displayIdentifier.hasPrefix("display:"),
                   let rawID = UInt32(displayIdentifier.replacingOccurrences(of: "display:", with: "")) {
                    targetDisplay = content.displays.first(where: { $0.displayID == rawID }) ?? content.displays.first
                } else {
                    targetDisplay = content.displays.first
                }
                guard let disp = targetDisplay else { return }
                filter = SCContentFilter(display: disp, excludingWindows: [])
                captureWidth = min(3840, disp.width)
                captureHeight = min(2160, disp.height)
            }

            let config = SCStreamConfiguration()
            config.width = captureWidth
            config.height = captureHeight
            config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            config.queueDepth = 4
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.showsCursor = true

            let scStream = SCStream(filter: filter, configuration: config, delegate: nil)
            try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
            try await scStream.startCapture()

            self.stream = scStream
            self.isRunning = true
        } catch {
            print("[ScreenCaptureSource] Failed to start capture: \(error)")
        }
    }

    public func stop() async {
        isRunning = false
        if let stream {
            try? await stream.stopCapture()
        }
        stream = nil
        bufferLock.withLock { $0 = nil }
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        bufferLock.withLock { $0 = pb }
    }

    public func latestTexture(compositor: MetalCompositor, commandBuffer: MTLCommandBuffer) -> MTLTexture? {
        guard let pb = bufferLock.withLock({ $0 }) else { return nil }
        return compositor.makeTexture(from: pb, commandBuffer: commandBuffer)
    }
}
