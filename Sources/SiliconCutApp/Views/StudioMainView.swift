import SwiftUI
import SiliconCutCore
import SiliconCutEngine

/// Main vMix-inspired broadcast production workspace for Apple Silicon macOS.
struct StudioMainView: View {
    let controller: ProductionController
    @State private var showSafeGuides = false
    @State private var showSettings = false
    @State private var showAudioMixer = true

    var body: some View {
        let store = controller.store

        VStack(spacing: 8) {
            // 1. Top Broadcast Control & Output Bar
            topStudioBar(store: store)

            // 2. Upper Stage: Preview Monitor | Transition Deck + T-Bar | Program Monitor
            HStack(spacing: 10) {
                MonitorCanvasView(
                    title: "PREVIEW",
                    inputName: store.input(for: store.previewInputID)?.name ?? "Nenhum",
                    bus: .preview,
                    compositor: controller.compositor,
                    showSafeGuides: showSafeGuides,
                    isFTBActive: false
                )

                TransitionBarView(store: store)

                MonitorCanvasView(
                    title: "PROGRAM",
                    inputName: store.input(for: store.programInputID)?.name ?? "Nenhum",
                    bus: .program,
                    compositor: controller.compositor,
                    showSafeGuides: showSafeGuides,
                    isFTBActive: store.transition.fadeToBlackActive
                )
            }
            .frame(maxHeight: 370)

            // 3. Lower Deck: Input Cards Grid + Docked Audio Mixer
            HStack(spacing: 10) {
                InputDeckView(store: store)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if showAudioMixer {
                    AudioMixerView(store: store)
                        .frame(width: 340)
                }
            }

            // 4. Bottom Telemetry & Event Log Status Bar
            bottomStatusBar(store: store)
        }
        .padding(10)
        .background(Color(red: 0.04, green: 0.05, blue: 0.08))
        .sheet(isPresented: $showSettings) {
            OutputSettingsSheet(store: store)
        }
    }

    // MARK: - Top Studio Bar

    private func topStudioBar(store: SwitcherStore) -> some View {
        HStack(spacing: 10) {
            // Brand + Silicon Badge
            HStack(spacing: 8) {
                Image(systemName: "film.stack.fill")
                    .font(.title3)
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 1) {
                    Text("SILICONCUT")
                        .font(.system(size: 13, weight: .black, design: .monospaced))
                    Text("APPLE SILICON METAL ENGINE")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            Divider().frame(height: 24)

            // Primary Broadcast Output Buttons (Record, Stream, External HDMI)
            outputPillButton(
                title: store.telemetry.isRecording
                    ? "REC \(formatDuration(store.telemetry.recordingDurationSeconds))"
                    : "RECORD",
                icon: "record.circle.fill",
                isActive: store.telemetry.isRecording,
                activeColor: .red
            ) {
                controller.toggleRecording()
            }

            outputPillButton(
                title: store.telemetry.isStreaming
                    ? "LIVE \(formatDuration(store.telemetry.streamingDurationSeconds))"
                    : "STREAM",
                icon: "dot.radiowaves.left.and.right",
                isActive: store.telemetry.isStreaming,
                activeColor: Color(red: 0.90, green: 0.16, blue: 0.24)
            ) {
                controller.toggleStreaming()
            }

            outputPillButton(
                title: "FULLSCREEN HDMI",
                icon: "display.2",
                isActive: store.telemetry.isExternalDisplayActive,
                activeColor: .blue
            ) {
                controller.toggleExternalDisplay()
            }

            Spacer()

            // Active Overlays Status Indicators (1..4)
            HStack(spacing: 4) {
                Text("DSK:")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                ForEach(store.overlays) { ov in
                    Text("\(ov.id)")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .frame(width: 20, height: 20)
                        .background(ov.isVisible ? Color.orange : Color.white.opacity(0.08))
                        .foregroundStyle(ov.isVisible ? .black : .secondary)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            }

            Divider().frame(height: 24)

            // View Toggles & Settings
            Toggle(isOn: $showSafeGuides) {
                Image(systemName: "viewfinder")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Mostrar Guias Safe Area (80% / 90%)")

            Toggle(isOn: $showAudioMixer) {
                Image(systemName: "slider.vertical.3")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Mostrar/Ocultar Mixer de Áudio")

            Button {
                controller.requestDevicePermissionsAndReconnect()
            } label: {
                Label("Câmera/Mic/Tela", systemImage: "video.badge.checkmark")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Solicitar permissões de Câmera, Microfone e Captura de Tela do macOS")

            Button {
                showSettings = true
            } label: {
                Label("Saídas / Config", systemImage: "gearshape.2.fill")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(red: 0.08, green: 0.10, blue: 0.15))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func outputPillButton(
        title: String,
        icon: String,
        isActive: Bool,
        activeColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(isActive ? activeColor : Color.white.opacity(0.09))
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom Telemetry Bar

    private func bottomStatusBar(store: SwitcherStore) -> some View {
        HStack(spacing: 14) {
            Label("\(store.resolution.width)x\(store.resolution.height) • \(store.frameRate.label)", systemImage: "speedometer")
            Label(String(format: "GPU: %.1f ms", store.telemetry.gpuFrameTimeMs), systemImage: "cpu.fill")
                .foregroundStyle(store.telemetry.gpuFrameTimeMs < 10 ? .green : .orange)
            Label("Web API :\(store.telemetry.webControllerPort)", systemImage: "network")
                .foregroundStyle(store.telemetry.webControllerRunning ? .cyan : .secondary)

            if store.telemetry.isRecording {
                Text(String(format: "REC: %.1f MB", store.telemetry.recordingFileSizeMB))
                    .foregroundStyle(.red)
            }
            if store.telemetry.isStreaming {
                Text(String(format: "RTMP: %.0f kbps", store.telemetry.streamBitrateKbps))
                    .foregroundStyle(.green)
            }

            Spacer()

            if let latestLog = store.eventLog.first {
                Text(latestLog)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(red: 0.07, green: 0.09, blue: 0.13))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}
