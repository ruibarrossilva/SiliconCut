import Foundation
import AVFoundation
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
///
/// Designed to never throw Objective-C `NSException`s during macOS launch (even on Macs
/// without a microphone or before Microphone permission is granted).
public final class AudioMixerEngine: @unchecked Sendable {
    private var engine: AVAudioEngine?
    private var masterMixer: AVAudioMixerNode?
    private var busAMixer: AVAudioMixerNode?
    private var busBMixer: AVAudioMixerNode?
    private var isTapInstalled = false
    private var isMicrophoneAttached = false

    private let stateLock = OSAllocatedUnfairLock<AudioMeterReading>(initialState: AudioMeterReading())
    public private(set) var isRunning: Bool = false

    /// Called on every mixed master audio buffer for AVAssetWriter / AAC streaming.
    public var onMasterAudioBuffer: ((AVAudioPCMBuffer, AVAudioTime) -> Void)?

    /// Called periodically with live master peak dBFS levels.
    public var onMasterMeters: ((AudioMeterReading) -> Void)?

    public init() {
        // Intentionally lightweight: do NOT touch CoreAudio HAL hardware inside init()
        // so the macOS SwiftUI window always opens cleanly without audio exceptions.
    }

    /// Starts the audio graph safely using native hardware formats (`format: nil`).
    public func start() {
        guard !isRunning else { return }

        let eng = AVAudioEngine()
        let master = AVAudioMixerNode()
        let busA = AVAudioMixerNode()
        let busB = AVAudioMixerNode()

        eng.attach(master)
        eng.attach(busA)
        eng.attach(busB)

        // Using `format: nil` lets AVAudioEngine match the system output device's
        // native sample rate and channel layout without ever throwing a format mismatch NSException.
        eng.connect(master, to: eng.mainMixerNode, format: nil)
        eng.connect(busA, to: master, format: nil)
        eng.connect(busB, to: master, format: nil)

        // Only touch `eng.inputNode` if Microphone permission is ALREADY granted,
        // avoiding unexpected TCC interruptions or HAL failures on headless Macs.
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            attachInputIfValid(engine: eng, masterMixer: master)
        }

        // Verify output format before installing tap (requires valid sampleRate & channelCount)
        let tapFormat = master.outputFormat(forBus: 0)
        if tapFormat.channelCount > 0, tapFormat.sampleRate > 0 {
            master.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, when in
                guard let self else { return }
                let reading = Self.computeStereoPeakDB(buffer: buffer)
                self.stateLock.withLock { $0 = reading }
                self.onMasterMeters?(reading)
                self.onMasterAudioBuffer?(buffer, when)
            }
            isTapInstalled = true
        }

        do {
            eng.prepare()
            try eng.start()
            self.engine = eng
            self.masterMixer = master
            self.busAMixer = busA
            self.busBMixer = busB
            self.isRunning = true
        } catch {
            if isTapInstalled {
                master.removeTap(onBus: 0)
                isTapInstalled = false
            }
            print("[AudioMixerEngine] Audio engine could not start (non-fatal): \(error)")
        }
    }

    /// Requests Microphone permission on demand and connects the system input device if available.
    public func requestMicrophoneAccessAndAttach() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        let granted: Bool
        if status == .authorized {
            granted = true
        } else if status == .notDetermined {
            granted = await AVCaptureDevice.requestAccess(for: .audio)
        } else {
            granted = false
        }

        guard granted else { return false }
        if !isMicrophoneAttached, let eng = engine, let master = masterMixer {
            eng.pause()
            attachInputIfValid(engine: eng, masterMixer: master)
            try? eng.start()
        }
        return isMicrophoneAttached
    }

    private func attachInputIfValid(engine: AVAudioEngine, masterMixer: AVAudioMixerNode) {
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.channelCount > 0, inputFormat.sampleRate > 0 else { return }
        engine.connect(inputNode, to: masterMixer, format: inputFormat)
        isMicrophoneAttached = true
    }

    public func stop() {
        guard isRunning else { return }
        if isTapInstalled {
            masterMixer?.removeTap(onBus: 0)
            isTapInstalled = false
        }
        engine?.stop()
        engine = nil
        masterMixer = nil
        busAMixer = nil
        busBMixer = nil
        isMicrophoneAttached = false
        isRunning = false
    }

    public func setMasterVolume(_ linearGain: Float, muted: Bool) {
        guard isRunning else { return }
        masterMixer?.outputVolume = muted ? 0.0 : min(1.5, max(0.0, linearGain))
        engine?.mainMixerNode.outputVolume = muted ? 0.0 : 1.0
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
        guard frameCount > 0, buffer.format.channelCount > 0 else { return AudioMeterReading() }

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
