import Foundation
import AVFAudio
import CoreMedia
import Accelerate
import os
import SiliconCutCore

/// Real-time audio levels snapshot sent to the SwiftUI mixer meters.
public struct AudioMeterReading: Sendable {
    public let leftDB: Float
    public let rightDB: Float

    public init(leftDB: Float = -60, rightDB: Float = -60) {
        self.leftDB = leftDB
        self.rightDB = rightDB
    }
}

/// Broadcast multi-bus audio engine built on AVAudioEngine with live stereo dBFS metering,
/// Audio-Follow-Video (AFV) gain automation, and master PCM tap for recording/streaming.
public final class AudioMixerEngine: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let masterMixer = AVAudioMixerNode()
    private let busAMixer = AVAudioMixerNode()
    private let busBMixer = AVAudioMixerNode()

    private let stateLock = OSAllocatedUnfairLock<AudioMeterReading>(initialState: AudioMeterReading())
    public private(set) var isRunning: Bool = false

    /// Called on every mixed master audio buffer (48kHz Stereo Float32 PCM) for AVAssetWriter / AAC streaming.
    public var onMasterAudioBuffer: ((AVAudioPCMBuffer, AVAudioTime) -> Void)?

    /// Called periodically with live master peak dBFS levels.
    public var onMasterMeters: ((AudioMeterReading) -> Void)?

    public init() {
        setupGraph()
    }

    private func setupGraph() {
        engine.attach(masterMixer)
        engine.attach(busAMixer)
        engine.attach(busBMixer)

        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)
        engine.connect(masterMixer, to: engine.mainMixerNode, format: format)
        engine.connect(busAMixer, to: masterMixer, format: format)
        engine.connect(busBMixer, to: masterMixer, format: format)

        // Attach live microphone / audio interface input into masterMixer if available
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        if inputFormat.channelCount > 0, inputFormat.sampleRate > 0 {
            engine.connect(inputNode, to: masterMixer, format: inputFormat)
        }

        // Install broadcast metering & encoder tap on master bus
        masterMixer.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, when in
            guard let self else { return }
            let reading = Self.computeStereoPeakDB(buffer: buffer)
            self.stateLock.withLock { $0 = reading }
            self.onMasterMeters?(reading)
            self.onMasterAudioBuffer?(buffer, when)
        }
    }

    public func start() {
        guard !isRunning else { return }
        do {
            try engine.start()
            isRunning = true
        } catch {
            print("[AudioMixerEngine] Could not start AVAudioEngine: \(error)")
        }
    }

    public func stop() {
        guard isRunning else { return }
        masterMixer.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
    }

    public func setMasterVolume(_ linearGain: Float, muted: Bool) {
        masterMixer.outputVolume = muted ? 0.0 : min(1.5, max(0.0, linearGain))
        engine.mainMixerNode.outputVolume = muted ? 0.0 : 1.0
    }

    public var latestMasterReading: AudioMeterReading {
        stateLock.withLock { $0 }
    }

    // MARK: - Accelerate/vDSP Fast Peak Calculation (Apple Silicon NEON SIMD)

    private static func computeStereoPeakDB(buffer: AVAudioPCMBuffer) -> AudioMeterReading {
        guard let floatData = buffer.floatChannelData else {
            return AudioMeterReading()
        }
        let frameCount = vDSP_Length(buffer.frameLength)
        guard frameCount > 0 else { return AudioMeterReading() }

        var leftPeak: Float = 0
        vDSP_maxmgv(floatData[0], 1, &leftPeak, frameCount)

        var rightPeak: Float = leftPeak
        if buffer.format.channelCount > 1 {
            vDSP_maxmgv(floatData[1], 1, &rightPeak, frameCount)
        }

        let leftDB = leftPeak > 0.00001 ? max(-60.0, 20.0 * log10(leftPeak)) : -60.0
        let rightDB = rightPeak > 0.00001 ? max(-60.0, 20.0 * log10(rightPeak)) : -60.0
        return AudioMeterReading(leftDB: leftDB, rightDB: rightDB)
    }
}
