import Foundation
import AVFoundation
import QuartzCore
import CoreVideo
import Metal
import os
import SiliconCutCore

/// Hardware-decoded DDR / Media File / HLS Stream input powered by AVPlayer + VideoToolbox.
public final class MediaPlayerSource: VideoSource, @unchecked Sendable {
    public let inputID: UUID
    private let sourceURL: URL?

    private var player: AVPlayer?
    private var videoOutput: AVPlayerItemVideoOutput?
    private var endObserver: NSObjectProtocol?
    private let pixelLock = OSAllocatedUnfairLock<CVPixelBuffer?>(initialState: nil)
    private var isLooping: Bool = true
    public private(set) var isRunning: Bool = false

    public init(inputID: UUID, sourceString: String) {
        self.inputID = inputID
        if sourceString.hasPrefix("http://") || sourceString.hasPrefix("https://") || sourceString.hasPrefix("rtsp://") {
            self.sourceURL = URL(string: sourceString)
        } else if !sourceString.isEmpty {
            self.sourceURL = URL(fileURLWithPath: (sourceString as NSString).expandingTildeInPath)
        } else {
            self.sourceURL = nil
        }
    }

    public func start() async {
        guard let url = sourceURL else { return }

        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: attrs)
        let item = AVPlayerItem(url: url)
        item.add(output)

        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.actionAtItemEnd = .none

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isLooping else { return }
            self.player?.seek(to: .zero)
            self.player?.play()
        }

        self.videoOutput = output
        self.player = avPlayer
        self.isRunning = true
        avPlayer.play()
    }

    public func stop() async {
        isRunning = false
        player?.pause()
        if let obs = endObserver {
            NotificationCenter.default.removeObserver(obs)
            endObserver = nil
        }
        player = nil
        videoOutput = nil
        pixelLock.withLock { $0 = nil }
    }

    public func play() {
        player?.play()
    }

    public func pause() {
        player?.pause()
    }

    public func restart() {
        player?.seek(to: .zero)
        player?.play()
    }

    public func seek(to seconds: Double) {
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player?.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    public func apply(playbackState: MediaPlaybackState) {
        isLooping = playbackState.isLooping
        if playbackState.isPlaying {
            player?.play()
        } else {
            player?.pause()
        }
    }

    public func latestTexture(compositor: MetalCompositor, commandBuffer: MTLCommandBuffer) -> MTLTexture? {
        if let output = videoOutput {
            let itemTime = output.itemTime(forHostTime: CACurrentMediaTime())
            if output.hasNewPixelBuffer(forItemTime: itemTime),
               let pb = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) {
                pixelLock.withLock { $0 = pb }
            }
        }
        guard let pb = pixelLock.withLock({ $0 }) else { return nil }
        return compositor.makeTexture(from: pb, commandBuffer: commandBuffer)
    }
}
