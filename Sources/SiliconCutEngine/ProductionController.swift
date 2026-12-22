import Foundation
import CoreMedia
import Metal
import SiliconCutCore

/// Top-level runtime orchestrator connecting the SwitcherStore, 60fps MetalCompositor,
/// Video Sources, AudioMixerEngine, HardwareEncoder, Recorder, RTMP Streamer,
/// External HDMI Display, and Port 8088 Web Controller.
@MainActor
public final class ProductionController {
    public let store: SwitcherStore
    public let compositor: MetalCompositor?
    public let sourceManager: SourceManager?
    public let audioEngine: AudioMixerEngine
    public let hardwareEncoder: HardwareEncoder
    public let recorder: RecorderOutput
    public let rtmpStreamer: RTMPStreamerOutput
    public let externalDisplay: ExternalDisplayOutput
    public let webController: WebControllerServer

    private var renderTimer: DispatchSourceTimer?
    private let renderQueue = DispatchQueue(label: "com.siliconcut.renderclock", qos: .userInteractive)
    private var telemetryTimer: Timer?
    private var frameCounter: Int64 = 0
    private var isStarted = false

    public init(store: SwitcherStore? = nil) {
        let resolvedStore = store ?? SwitcherStore()
        self.store = resolvedStore
        self.compositor = MetalCompositor()
        self.sourceManager = compositor.map { SourceManager(device: $0.device) }
        self.audioEngine = AudioMixerEngine()
        self.hardwareEncoder = HardwareEncoder()
        self.recorder = RecorderOutput()
        self.rtmpStreamer = RTMPStreamerOutput()
        self.externalDisplay = ExternalDisplayOutput()
        self.webController = WebControllerServer(store: resolvedStore, port: 8088)

        wireCallbacks()
    }

    private func wireCallbacks() {
        store.onInputAdded = { [weak self] input in
            self?.sourceManager?.register(input: input)
        }
        store.onInputRemoved = { [weak self] id in
            self?.sourceManager?.unregister(inputID: id)
        }
        store.onInputUpdated = { [weak self] input in
            self?.sourceManager?.update(input: input)
        }
        store.onProgramChanged = { [weak self] newProgramID in
            guard let self, let id = newProgramID,
                  let input = self.store.input(for: id),
                  input.kind == .mediaFile,
                  let state = input.mediaState,
                  state.autoPlayOnTransition else { return }
            if state.autoRestartOnTransition {
                self.sourceManager?.mediaSource(for: id)?.restart()
            } else {
                self.sourceManager?.mediaSource(for: id)?.play()
            }
        }

        compositor?.onProgramPixelBuffer = { [weak self] pixelBuffer, pts in
            guard let self else { return }
            if self.recorder.isRecording {
                self.recorder.appendVideo(pixelBuffer: pixelBuffer, presentationTime: pts)
            }
            if self.rtmpStreamer.state == .publishing {
                self.hardwareEncoder.encode(pixelBuffer: pixelBuffer, presentationTime: pts)
            }
        }

        compositor?.onFrameTelemetry = { [weak self] gpuMs in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.store.telemetry.gpuFrameTimeMs = (self.store.telemetry.gpuFrameTimeMs * 0.85) + (gpuMs * 0.15)
            }
        }

        hardwareEncoder.onEncodedSampleBuffer = { [weak self] sampleBuffer, isKeyframe in
            self?.rtmpStreamer.sendEncodedVideoSampleBuffer(sampleBuffer, isKeyframe: isKeyframe)
        }

        rtmpStreamer.onStateChanged = { [weak self] state, message in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.store.telemetry.isStreaming = (state == .publishing)
                if let message {
                    self.store.log("RTMP: \(message)")
                }
            }
        }
    }

    // MARK: - Lifecycle

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        for input in store.inputs {
            sourceManager?.register(input: input)
        }

        audioEngine.start()
        webController.start()
        store.telemetry.webControllerRunning = true

        startMasterRenderClock()
        startTelemetryPolling()
        store.log("Motor Metal Apple Silicon iniciado (\(store.resolution.rawValue) @ \(store.frameRate.label)).")
    }

    /// Requests Camera, Microphone, and Screen Recording permissions on demand and starts authorized sources.
    public func requestDevicePermissionsAndReconnect() {
        Task { @MainActor in
            let camOK = await CameraCaptureSource.requestCameraPermission()
            let micOK = await audioEngine.requestMicrophoneAccessAndAttach()
            let screenOK = ScreenCaptureSource.requestScreenCapturePermission()

            for input in store.inputs {
                if (input.kind == .camera || input.kind == .captureCard) && camOK {
                    sourceManager?.register(input: input)
                } else if input.kind == .screenCapture && screenOK {
                    sourceManager?.register(input: input)
                }
            }
            store.log("Permissões — Câmera: \(camOK ? "OK" : "Pendente"), Mic: \(micOK ? "OK" : "Pendente"), Tela: \(screenOK ? "OK" : "Abra Ajustes do Sistema").")
        }
    }

    public func stop() {
        isStarted = false
        renderTimer?.cancel()
        renderTimer = nil
        telemetryTimer?.invalidate()
        telemetryTimer = nil

        if rtmpStreamer.state != .disconnected { rtmpStreamer.stop() }
        hardwareEncoder.invalidate()
        externalDisplay.stop()
        webController.stop()
        audioEngine.stop()
        sourceManager?.stopAll()
    }

    private func startMasterRenderClock() {
        renderTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: renderQueue)
        let fps = store.frameRate.rawValue
        let intervalNs = UInt64((1.0 / fps) * 1_000_000_000.0)

        timer.schedule(deadline: .now(), repeating: .nanoseconds(Int(intervalNs)), leeway: .microseconds(250))
        timer.setEventHandler { [weak self] in
            guard let self, let compositor = self.compositor, let sources = self.sourceManager else { return }
            let snapshot = self.store.currentRenderSnapshot()
            self.frameCounter += 1
            let timescale = CMTimeScale(max(24, Int(round(snapshot.frameRate.rawValue * 100))))
            let pts = CMTime(value: self.frameCounter * 100, timescale: timescale)

            compositor.renderFrame(
                snapshot: snapshot,
                sourceProvider: { inputID, cmd in
                    sources.texture(for: inputID, compositor: compositor, commandBuffer: cmd)
                },
                presentationTime: pts
            )
        }
        timer.resume()
        self.renderTimer = timer
    }

    private func startTelemetryPolling() {
        telemetryTimer?.invalidate()
        telemetryTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let masterReading = self.audioEngine.latestMasterReading
                self.store.masterAudio.peakLeftDB = masterReading.leftDB
                self.store.masterAudio.peakRightDB = masterReading.rightDB
                self.audioEngine.setMasterVolume(self.store.masterAudio.gainLinear, muted: self.store.masterAudio.isMuted)

                // Sync per-channel meter readouts with AFV gain weighting
                for idx in self.store.audioChannels.indices {
                    let chID = self.store.audioChannels[idx].id
                    let effGain = self.store.effectiveAudioGain(for: chID)
                    if effGain > 0.01 {
                        self.store.audioChannels[idx].peakLeftDB = max(-60, masterReading.leftDB + 20 * log10(effGain))
                        self.store.audioChannels[idx].peakRightDB = max(-60, masterReading.rightDB + 20 * log10(effGain))
                    } else {
                        self.store.audioChannels[idx].peakLeftDB = -60
                        self.store.audioChannels[idx].peakRightDB = -60
                    }
                }

                let recStats = self.recorder.currentStats()
                self.store.telemetry.isRecording = self.recorder.isRecording
                self.store.telemetry.recordingDurationSeconds = recStats.durationSeconds
                self.store.telemetry.recordingFileSizeMB = recStats.fileSizeMB

                let stStats = self.rtmpStreamer.currentStats()
                self.store.telemetry.streamingDurationSeconds = stStats.durationSeconds
                self.store.telemetry.streamBitrateKbps = stStats.bitrateKbps
                self.store.telemetry.isExternalDisplayActive = self.externalDisplay.isActive
                self.store.telemetry.actualFPS = self.store.frameRate.rawValue
            }
        }
    }

    // MARK: - Output Actions

    public func toggleRecording() {
        if recorder.isRecording {
            Task {
                let url = await recorder.stop()
                store.telemetry.isRecording = false
                if let url {
                    store.log("Gravação salva em: \(url.lastPathComponent)")
                }
            }
        } else {
            do {
                let url = try recorder.start(
                    config: store.recordingConfig,
                    resolution: store.resolution,
                    frameRate: store.frameRate
                )
                store.telemetry.isRecording = true
                store.log("Gravando (\(store.recordingConfig.codec.rawValue)): \(url.lastPathComponent)")
            } catch {
                store.log("Erro ao iniciar gravação: \(error.localizedDescription)")
            }
        }
    }

    public func toggleStreaming() {
        if rtmpStreamer.state == .publishing || rtmpStreamer.state == .connecting {
            rtmpStreamer.stop()
            hardwareEncoder.invalidate()
            store.telemetry.isStreaming = false
            store.log("Transmissão RTMP encerrada.")
            return
        }

        guard let activeTarget = store.streamTargets.first(where: { $0.isEnabled && !$0.streamKey.isEmpty }) else {
            store.log("Configure uma Stream Key em 'Saídas / Stream' antes de transmitir.")
            return
        }

        do {
            try hardwareEncoder.configure(
                width: store.resolution.width,
                height: store.resolution.height,
                frameRate: store.frameRate.rawValue,
                codec: .h264,
                bitrateKbps: activeTarget.videoBitrateKbps,
                keyframeIntervalSeconds: activeTarget.keyframeIntervalSeconds
            )
            rtmpStreamer.start(target: activeTarget)
        } catch {
            store.log("Falha no encoder VideoToolbox: \(error.localizedDescription)")
        }
    }

    public func toggleExternalDisplay() {
        guard let compositor else { return }
        externalDisplay.toggle(compositor: compositor)
        store.telemetry.isExternalDisplayActive = externalDisplay.isActive
        store.log("Saída Externa HDMI \(externalDisplay.isActive ? "ATIVADA" : "DESATIVADA")")
    }
}
