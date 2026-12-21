import SwiftUI
import SiliconCutCore

/// Configuration modal for Master Production Resolution/FPS, Local Hardware Recording (ProRes/HEVC/H.264),
/// RTMP Live Streaming Destinations, and Port 8088 Web Controller API.
struct OutputSettingsSheet: View {
    @Bindable var store: SwitcherStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Configurações de Produção & Saídas (Apple Silicon)", systemImage: "cpu")
                    .font(.title3.bold())
                Spacer()
                Button("Concluir") {
                    store.publishRenderSnapshot()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }

            TabView {
                // Master Production Pipeline
                Form {
                    Picker("Resolução Master (Metal)", selection: $store.resolution) {
                        ForEach(VideoResolution.allCases) { res in
                            Text(res.rawValue).tag(res)
                        }
                    }
                    Picker("Frame Rate Master", selection: $store.frameRate) {
                        ForEach(FrameRate.allCases) { fps in
                            Text(fps.label).tag(fps)
                        }
                    }
                    Text("Pipeline zero-copy IOSurface + CVMetalTextureCache otimizado para Unified Memory dos chips M1 / M2 / M3 / M4.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .tabItem { Label("Master", systemImage: "display") }

                // Hardware Recording (ProRes / HEVC / H.264)
                Form {
                    Picker("Codec Apple Media Engine", selection: $store.recordingConfig.codec) {
                        ForEach(VideoCodec.allCases) { codec in
                            Text(codec.rawValue).tag(codec)
                        }
                    }
                    TextField("Pasta de Destino", text: $store.recordingConfig.directoryPath)
                    TextField("Prefixo do Arquivo", text: $store.recordingConfig.filePrefix)
                    if store.recordingConfig.codec == .h264 || store.recordingConfig.codec == .hevc {
                        Stepper(
                            "Bitrate de Gravação: \(store.recordingConfig.bitrateMbps) Mbps",
                            value: $store.recordingConfig.bitrateMbps,
                            in: 4...120,
                            step: 2
                        )
                    }
                }
                .tabItem { Label("Gravação", systemImage: "record.circle") }

                // RTMP Live Streaming
                Form {
                    ForEach($store.streamTargets) { $target in
                        Section(target.name) {
                            Toggle("Ativo", isOn: $target.isEnabled)
                            TextField("Servidor RTMP", text: $target.rtmpURL)
                            SecureField("Stream Key", text: $target.streamKey)
                            Stepper("Video Bitrate: \(target.videoBitrateKbps) kbps", value: $target.videoBitrateKbps, in: 1500...25000, step: 500)
                        }
                    }
                }
                .tabItem { Label("Stream RTMP", systemImage: "dot.radiowaves.left.and.right") }

                // Web Controller & HTTP API
                Form {
                    LabeledContent("Status do Servidor Web", value: store.telemetry.webControllerRunning ? "Ativo na porta \(store.telemetry.webControllerPort)" : "Parado")
                    LabeledContent("Web Controller (iPad / Celular)", value: "http://<IP-DO-SEU-MAC>:\(store.telemetry.webControllerPort)/")
                    Section("Endpoints REST (Compatível com Companion / Stream Deck)") {
                        Text("GET /api?Function=Cut")
                        Text("GET /api?Function=Fade&Duration=500")
                        Text("GET /api?Function=PreviewInput&Input=2")
                        Text("GET /api?Function=OverlayInput1&Input=4")
                        Text("GET /api/state")
                    }
                    .font(.system(.caption, design: .monospaced))
                }
                .tabItem { Label("Web Controller", systemImage: "iphone.radiowaves.left.and.right") }
            }
        }
        .padding(20)
        .frame(width: 580, height: 430)
    }
}
