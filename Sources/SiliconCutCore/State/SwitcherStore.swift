import Foundation
import Observation
import os

/// Immutable, lock-free snapshot passed from the UI/control layer to the 60fps Metal compositor thread.
public struct RenderSnapshot: Sendable {
    public let previewInputID: UUID?
    public let programInputID: UUID?
    public let inputsByID: [UUID: VideoInput]
    public let transition: TransitionState
    public let overlays: [OverlayChannelState]
    public let resolution: VideoResolution
    public let frameRate: FrameRate

    public init(
        previewInputID: UUID?,
        programInputID: UUID?,
        inputsByID: [UUID: VideoInput],
        transition: TransitionState,
        overlays: [OverlayChannelState],
        resolution: VideoResolution,
        frameRate: FrameRate
    ) {
        self.previewInputID = previewInputID
        self.programInputID = programInputID
        self.inputsByID = inputsByID
        self.transition = transition
        self.overlays = overlays
        self.resolution = resolution
        self.frameRate = frameRate
    }
}

/// Central broadcast state store for SiliconCut (vMix-style PVW/PGM + 4 Overlays + Audio Mixer + API).
@Observable
@MainActor
public final class SwitcherStore {
    // MARK: - Production Config
    public var resolution: VideoResolution = .fullHD1080
    public var frameRate: FrameRate = .fps60

    // MARK: - Inputs & Buses
    public var inputs: [VideoInput] = []
    public var previewInputID: UUID?
    public var programInputID: UUID?
    public var selectedCategory: InputCategory = .all
    public var inspectingInputID: UUID?

    // MARK: - Transitions & Overlays
    public var transition: TransitionState = TransitionState()
    public var overlays: [OverlayChannelState] = (1...4).map { OverlayChannelState(id: $0) }

    // MARK: - Audio
    public var audioChannels: [AudioChannelState] = []
    public var masterAudio: MasterAudioState = MasterAudioState()

    // MARK: - Outputs & Telemetry
    public var streamTargets: [StreamTarget] = [.defaultYouTube, .defaultTwitch]
    public var recordingConfig: RecordingConfig = RecordingConfig()
    public var telemetry: OutputTelemetry = OutputTelemetry()
    public var eventLog: [String] = []

    // MARK: - Internal Transition Animator State
    private var transitionStartTime: Date?
    private var animationTimer: Timer?

    /// Thread-safe snapshot box read by the real-time Metal render thread at 60fps.
    private let snapshotLock = OSAllocatedUnfairLock<RenderSnapshot>(
        initialState: RenderSnapshot(
            previewInputID: nil,
            programInputID: nil,
            inputsByID: [:],
            transition: TransitionState(),
            overlays: (1...4).map { OverlayChannelState(id: $0) },
            resolution: .fullHD1080,
            frameRate: .fps60
        )
    )

    /// Hooks notified when inputs are added/removed or output states change.
    public var onInputAdded: ((VideoInput) -> Void)?
    public var onInputRemoved: ((UUID) -> Void)?
    public var onInputUpdated: ((VideoInput) -> Void)?
    public var onProgramChanged: ((UUID?) -> Void)?

    public init(loadDefaultPreset: Bool = true) {
        if loadDefaultPreset {
            seedDefaultStudioPreset()
        }
        publishRenderSnapshot()
    }

    // MARK: - Default Studio Preset

    public func seedDefaultStudioPreset() {
        let bars = VideoInput(
            number: 1,
            name: "SMPTE HD Bars",
            kind: .colorBars,
            sourceIdentifier: "builtin:smpte",
            hasAudio: false
        )
        let cam1 = VideoInput(
            number: 2,
            name: "CAM 1 — Principal",
            kind: .camera,
            sourceIdentifier: "default-camera",
            hasAudio: true
        )
        let screen = VideoInput(
            number: 3,
            name: "MAC — Captura de Tela",
            kind: .screenCapture,
            sourceIdentifier: "main-display",
            hasAudio: true
        )
        let lowerThird = VideoInput(
            number: 4,
            name: "GC — Tarja Ao Vivo",
            kind: .title,
            sourceIdentifier: "title:lower-third",
            titleConfig: TitleConfiguration(
                style: .lowerThirdModern,
                headline: "AO VIVO • SILICONCUT STUDIO",
                subtitle: "Sistema de Corte Nativo Apple Silicon • Metal 60fps",
                accentHex: "#E53935"
            ),
            hasAudio: false
        )
        let scoreboard = VideoInput(
            number: 5,
            name: "GC — Placar Esportivo",
            kind: .title,
            sourceIdentifier: "title:scoreboard",
            titleConfig: TitleConfiguration(
                style: .scoreboard,
                headline: "FINAL AO VIVO",
                subtitle: "2º TEMPO • 34:12",
                accentHex: "#1E88E5",
                scoreHome: 2,
                scoreAway: 1,
                teamHome: "BRA",
                teamAway: "ARG"
            ),
            hasAudio: false
        )
        let matte = VideoInput(
            number: 6,
            name: "Fundo Estúdio",
            kind: .colorMatte,
            sourceIdentifier: "matte:studio",
            matteColorHex: "#0B1221",
            hasAudio: false
        )

        inputs = [bars, cam1, screen, lowerThird, scoreboard, matte]
        programInputID = bars.id
        previewInputID = cam1.id

        audioChannels = inputs.filter(\.hasAudio).map { input in
            AudioChannelState(
                id: input.id,
                label: input.name,
                gainLinear: 0.85,
                audioFollowVideo: true
            )
        }

        overlays[0].inputID = lowerThird.id
        overlays[1].inputID = scoreboard.id

        log("Preset inicial carregado com \(inputs.count) entradas.")
        publishRenderSnapshot()
    }

    // MARK: - Snapshot Access (Thread-Safe for Metal Thread)

    public nonisolated func currentRenderSnapshot() -> RenderSnapshot {
        snapshotLock.withLock { $0 }
    }

    public func publishRenderSnapshot() {
        let dict = Dictionary(uniqueKeysWithValues: inputs.map { ($0.id, $0) })
        let snap = RenderSnapshot(
            previewInputID: previewInputID,
            programInputID: programInputID,
            inputsByID: dict,
            transition: transition,
            overlays: overlays,
            resolution: resolution,
            frameRate: frameRate
        )
        snapshotLock.withLock { $0 = snap }
    }

    // MARK: - Input Management

    public var filteredInputs: [VideoInput] {
        guard selectedCategory != .all else { return inputs }
        return inputs.filter { $0.kind.category == selectedCategory }
    }

    public func input(for id: UUID?) -> VideoInput? {
        guard let id else { return nil }
        return inputs.first { $0.id == id }
    }

    public func input(byNumber number: Int) -> VideoInput? {
        inputs.first { $0.number == number }
    }

    @discardableResult
    public func addInput(
        name: String,
        kind: InputKind,
        sourceIdentifier: String = "",
        titleConfig: TitleConfiguration? = nil,
        matteColorHex: String = "#101828"
    ) -> VideoInput {
        let nextNumber = (inputs.map(\.number).max() ?? 0) + 1
        let hasAudio = (kind == .camera || kind == .captureCard || kind == .mediaFile || kind == .screenCapture || kind == .networkStream)
        let resolvedTitle = kind == .title ? (titleConfig ?? TitleConfiguration()) : nil
        let mediaState = kind == .mediaFile ? MediaPlaybackState() : nil

        let newInput = VideoInput(
            number: nextNumber,
            name: name.isEmpty ? "\(kind.rawValue) \(nextNumber)" : name,
            kind: kind,
            sourceIdentifier: sourceIdentifier,
            matteColorHex: matteColorHex,
            titleConfig: resolvedTitle,
            mediaState: mediaState,
            hasAudio: hasAudio
        )
        inputs.append(newInput)

        if hasAudio {
            audioChannels.append(AudioChannelState(id: newInput.id, label: newInput.name))
        }

        if programInputID == nil {
            programInputID = newInput.id
        } else if previewInputID == nil {
            previewInputID = newInput.id
        }

        publishRenderSnapshot()
        onInputAdded?(newInput)
        log("Entrada #\(newInput.number) adicionada: \(newInput.name) (\(kind.rawValue))")
        return newInput
    }

    public func removeInput(id: UUID) {
        inputs.removeAll { $0.id == id }
        audioChannels.removeAll { $0.id == id }
        for idx in overlays.indices where overlays[idx].inputID == id {
            overlays[idx].inputID = nil
            overlays[idx].isVisible = false
            overlays[idx].opacity = 0
        }
        if previewInputID == id { previewInputID = inputs.first?.id }
        if programInputID == id { programInputID = inputs.first?.id }
        if inspectingInputID == id { inspectingInputID = nil }
        renumberInputs()
        publishRenderSnapshot()
        onInputRemoved?(id)
        log("Entrada removida.")
    }

    public func updateInput(_ updated: VideoInput) {
        guard let index = inputs.firstIndex(where: { $0.id == updated.id }) else { return }
        inputs[index] = updated
        if let audioIndex = audioChannels.firstIndex(where: { $0.id == updated.id }) {
            audioChannels[audioIndex].label = updated.name
        }
        publishRenderSnapshot()
        onInputUpdated?(updated)
    }

    private func renumberInputs() {
        for idx in inputs.indices {
            inputs[idx].number = idx + 1
        }
    }

    // MARK: - Tally Calculation

    public func tallyState(for inputID: UUID) -> TallyState {
        if programInputID == inputID { return .program }
        if overlays.contains(where: { $0.isVisible && $0.inputID == inputID }) { return .overlay }
        if previewInputID == inputID { return .preview }
        return .off
    }

    // MARK: - Switching & Transitions

    public func setPreview(inputID: UUID) {
        guard inputs.contains(where: { $0.id == inputID }) else { return }
        previewInputID = inputID
        publishRenderSnapshot()
    }

    public func cutDirect(inputID: UUID) {
        guard inputs.contains(where: { $0.id == inputID }) else { return }
        let oldProgram = programInputID
        programInputID = inputID
        if let oldProgram, oldProgram != inputID {
            previewInputID = oldProgram
        }
        transition.isTransitioning = false
        transition.progress = 0
        transition.isManualTBar = false
        publishRenderSnapshot()
        onProgramChanged?(programInputID)
    }

    /// Instant hard cut swapping Preview and Program buses.
    public func cut() {
        cancelActiveTransition()
        let oldProgram = programInputID
        let oldPreview = previewInputID
        guard let nextProgram = oldPreview else { return }
        programInputID = nextProgram
        previewInputID = oldProgram ?? nextProgram
        transition.progress = 0
        transition.isTransitioning = false
        transition.isManualTBar = false
        publishRenderSnapshot()
        onProgramChanged?(programInputID)
        log("CUT -> \(input(for: programInputID)?.name ?? "PGM")")
    }

    /// Triggers an animated GPU transition (Fade, Wipe, Slide, Zoom, Dip to Black).
    public func triggerTransition(type: TransitionType? = nil, durationMs: Int? = nil) {
        let chosenType = type ?? transition.activeType
        let chosenDuration = max(50, durationMs ?? transition.durationMs)

        if chosenType == .cut {
            cut()
            return
        }

        guard previewInputID != nil else { return }
        cancelActiveTransition()

        transition.activeType = chosenType
        transition.durationMs = chosenDuration
        transition.progress = 0.0
        transition.isTransitioning = true
        transition.isManualTBar = false
        transitionStartTime = Date()
        publishRenderSnapshot()

        let durationSeconds = Double(chosenDuration) / 1000.0
        animationTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let start = self.transitionStartTime else { return }
                let elapsed = Date().timeIntervalSince(start)
                let rawProgress = min(1.0, Float(elapsed / durationSeconds))
                // Smoothstep broadcast easing
                let eased = rawProgress * rawProgress * (3.0 - 2.0 * rawProgress)
                self.transition.progress = eased
                self.publishRenderSnapshot()

                if rawProgress >= 1.0 {
                    self.completeTransition()
                }
            }
        }
    }

    /// Manual T-Bar fader control (0.0 -> 1.0). Swaps buses when reaching 1.0.
    public func setTBarProgress(_ value: Float) {
        let clamped = min(1.0, max(0.0, value))
        animationTimer?.invalidate()
        animationTimer = nil

        if clamped >= 0.995 {
            completeTransition()
            return
        }

        transition.isManualTBar = clamped > 0.005
        transition.isTransitioning = clamped > 0.005
        transition.progress = clamped
        publishRenderSnapshot()
    }

    /// QuickPlay (vMix style): loads an input to Preview and immediately Fades it to Program.
    public func quickPlay(inputID: UUID) {
        setPreview(inputID: inputID)
        triggerTransition(type: .fade, durationMs: 400)
    }

    /// Toggles Fade To Black (FTB) on the master program output.
    public func toggleFadeToBlack() {
        transition.fadeToBlackActive.toggle()
        transition.fadeToBlackProgress = transition.fadeToBlackActive ? 1.0 : 0.0
        publishRenderSnapshot()
        log("FTB \(transition.fadeToBlackActive ? "ATIVADO" : "DESATIVADO")")
    }

    private func completeTransition() {
        animationTimer?.invalidate()
        animationTimer = nil
        transitionStartTime = nil

        let oldProgram = programInputID
        if let nextProgram = previewInputID {
            programInputID = nextProgram
            previewInputID = oldProgram ?? nextProgram
        }
        transition.progress = 0.0
        transition.isTransitioning = false
        transition.isManualTBar = false
        publishRenderSnapshot()
        onProgramChanged?(programInputID)
    }

    private func cancelActiveTransition() {
        animationTimer?.invalidate()
        animationTimer = nil
        transitionStartTime = nil
    }

    // MARK: - Overlay Channels (DSK 1..4)

    public func toggleOverlay(channel: Int, inputID: UUID) {
        guard let index = overlays.firstIndex(where: { $0.id == channel }) else { return }
        if overlays[index].isVisible && overlays[index].inputID == inputID {
            overlays[index].isVisible = false
            overlays[index].opacity = 0.0
            log("Overlay \(channel) OFF")
        } else {
            overlays[index].inputID = inputID
            overlays[index].isVisible = true
            overlays[index].opacity = 1.0
            log("Overlay \(channel) ON -> \(input(for: inputID)?.name ?? "")")
        }
        publishRenderSnapshot()
    }

    public func clearAllOverlays() {
        for idx in overlays.indices {
            overlays[idx].isVisible = false
            overlays[idx].opacity = 0.0
        }
        publishRenderSnapshot()
        log("Todos os overlays desativados.")
    }

    // MARK: - Audio Control Helpers

    public func effectiveAudioGain(for channelID: UUID) -> Float {
        guard !masterAudio.isMuted else { return 0.0 }
        guard let ch = audioChannels.first(where: { $0.id == channelID }) else { return 0.0 }
        if ch.isMuted { return 0.0 }

        let anySolo = audioChannels.contains(where: \.isSolo)
        if anySolo && !ch.isSolo { return 0.0 }

        var afvMultiplier: Float = 1.0
        if ch.audioFollowVideo {
            if programInputID == channelID && !transition.isTransitioning {
                afvMultiplier = 1.0
            } else if transition.isTransitioning {
                if programInputID == channelID {
                    afvMultiplier = 1.0 - transition.progress
                } else if previewInputID == channelID {
                    afvMultiplier = transition.progress
                } else {
                    afvMultiplier = 0.0
                }
            } else {
                afvMultiplier = 0.0
            }
        }

        return ch.gainLinear * afvMultiplier * masterAudio.gainLinear
    }

    // MARK: - vMix-Compatible REST / Web Controller Command Router

    /// Executes commands such as `/api?Function=Cut`, `Fade`, `PreviewInput&Input=2`, `OverlayInput1&Input=4`.
    @discardableResult
    public func executeAPICommand(function: String, params: [String: String]) -> String {
        let fn = function.lowercased()
        let inputParam = params["input"] ?? params["Input"]
        let durationParam = (params["duration"] ?? params["Duration"]).flatMap(Int.init)

        func resolveInput() -> VideoInput? {
            guard let raw = inputParam else { return nil }
            if let num = Int(raw) { return input(byNumber: num) }
            if let uuid = UUID(uuidString: raw) { return input(for: uuid) }
            return inputs.first { $0.name.localizedCaseInsensitiveContains(raw) }
        }

        switch fn {
        case "cut":
            if let target = resolveInput() {
                cutDirect(inputID: target.id)
            } else {
                cut()
            }
            return "OK: Cut"

        case "fade":
            if let target = resolveInput() { setPreview(inputID: target.id) }
            triggerTransition(type: .fade, durationMs: durationParam)
            return "OK: Fade"

        case "wipe", "wipeleft":
            if let target = resolveInput() { setPreview(inputID: target.id) }
            triggerTransition(type: .wipeLeft, durationMs: durationParam)
            return "OK: WipeLeft"

        case "slide":
            if let target = resolveInput() { setPreview(inputID: target.id) }
            triggerTransition(type: .slideLeft, durationMs: durationParam)
            return "OK: Slide"

        case "zoom":
            if let target = resolveInput() { setPreview(inputID: target.id) }
            triggerTransition(type: .zoom, durationMs: durationParam)
            return "OK: Zoom"

        case "ftb", "fadetoblack":
            toggleFadeToBlack()
            return "OK: FTB"

        case "previewinput":
            guard let target = resolveInput() else { return "ERR: Input not found" }
            setPreview(inputID: target.id)
            return "OK: PreviewInput \(target.number)"

        case "quickplay":
            guard let target = resolveInput() else { return "ERR: Input not found" }
            quickPlay(inputID: target.id)
            return "OK: QuickPlay \(target.number)"

        case "overlayinput1", "overlayinput2", "overlayinput3", "overlayinput4":
            let chNum = Int(String(fn.last ?? "1")) ?? 1
            guard let target = resolveInput() ?? input(for: overlays[chNum - 1].inputID) else {
                return "ERR: Overlay input not found"
            }
            toggleOverlay(channel: chNum, inputID: target.id)
            return "OK: Overlay \(chNum)"

        case "overlayinputalloff":
            clearAllOverlays()
            return "OK: Overlays Cleared"

        case "settitletext":
            guard var target = resolveInput(), var cfg = target.titleConfig else {
                return "ERR: Title input not found"
            }
            if let h = params["headline"] ?? params["Value"] { cfg.headline = h }
            if let s = params["subtitle"] { cfg.subtitle = s }
            target.titleConfig = cfg
            updateInput(target)
            return "OK: Title Updated"

        default:
            return "ERR: Unknown Function '\(function)'"
        }
    }

    public func log(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let entry = "[\(formatter.string(from: Date()))] \(message)"
        eventLog.insert(entry, at: 0)
        if eventLog.count > 100 {
            eventLog.removeLast(eventLog.count - 100)
        }
    }
}
