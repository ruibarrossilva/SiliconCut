import SwiftUI
import AppKit
import UniformTypeIdentifiers
import SiliconCutCore
import SiliconCutEngine

/// Bottom Input Deck with category filter tabs, vMix-style Input Cards (with 1-4 Overlay triggers
/// and live tally borders), Add Input modal sheet, and live Input Inspector (Chroma Key, Color, PiP, CG).
struct InputDeckView: View {
    @Bindable var store: SwitcherStore
    @State private var showAddSheet = false

    private let columns = [
        GridItem(.adaptive(minimum: 205, maximum: 250), spacing: 10)
    ]

    var body: some View {
        VStack(spacing: 0) {
            // Category Tabs + Add Input Button
            HStack(spacing: 6) {
                Button {
                    showAddSheet = true
                } label: {
                    Label("Add Input", systemImage: "plus.circle.fill")
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.blue)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)

                Divider()
                    .frame(height: 18)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(InputCategory.allCases) { category in
                            let selected = store.selectedCategory == category
                            Button {
                                store.selectedCategory = category
                            } label: {
                                Text(category.rawValue)
                                    .font(.system(size: 11, weight: selected ? .bold : .medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(selected ? Color.white.opacity(0.16) : Color.clear)
                                    .foregroundStyle(selected ? .white : .secondary)
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Spacer()

                Button {
                    store.clearAllOverlays()
                } label: {
                    Label("Clear Overlays", systemImage: "rectangle.stack.badge.minus")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.18))
                        .foregroundStyle(.orange)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.04))

            Divider()

            // Input Cards Grid
            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(store.filteredInputs) { input in
                        InputCardView(
                            input: input,
                            tally: store.tallyState(for: input.id),
                            activeOverlayChannels: activeOverlayChannels(for: input.id),
                            onPreview: { store.setPreview(inputID: input.id) },
                            onCutDirect: { store.cutDirect(inputID: input.id) },
                            onQuickPlay: { store.quickPlay(inputID: input.id) },
                            onToggleOverlay: { ch in store.toggleOverlay(channel: ch, inputID: input.id) },
                            onInspect: { store.inspectingInputID = input.id },
                            onDelete: { store.removeInput(id: input.id) }
                        )
                    }
                }
                .padding(10)
            }
        }
        .background(Color(red: 0.06, green: 0.08, blue: 0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .sheet(isPresented: $showAddSheet) {
            AddInputSheet(store: store)
        }
        .sheet(isPresented: Binding(
            get: { store.inspectingInputID != nil },
            set: { if !$0 { store.inspectingInputID = nil } }
        )) {
            if let id = store.inspectingInputID, let inp = store.input(for: id) {
                InputInspectorSheet(input: inp) { updated in
                    store.updateInput(updated)
                }
            }
        }
    }

    private func activeOverlayChannels(for inputID: UUID) -> Set<Int> {
        Set(store.overlays.filter { $0.isVisible && $0.inputID == inputID }.map(\.id))
    }
}

// MARK: - Individual vMix-style Input Card

private struct InputCardView: View {
    let input: VideoInput
    let tally: TallyState
    let activeOverlayChannels: Set<Int>
    let onPreview: () -> Void
    let onCutDirect: () -> Void
    let onQuickPlay: () -> Void
    let onToggleOverlay: (Int) -> Void
    let onInspect: () -> Void
    let onDelete: () -> Void

    private var tallyColor: Color {
        switch tally {
        case .program: return Color(red: 0.94, green: 0.27, blue: 0.27)
        case .preview: return Color(red: 0.13, green: 0.77, blue: 0.37)
        case .overlay: return Color.orange
        case .off: return Color.white.opacity(0.14)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Card Header (Number + Name + Tally Badge)
            HStack(spacing: 6) {
                Text("\(input.number)")
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .frame(width: 20, height: 18)
                    .background(tally == .off ? Color.white.opacity(0.12) : tallyColor)
                    .foregroundStyle(tally == .off ? .white : .black)
                    .clipShape(RoundedRectangle(cornerRadius: 4))

                Text(input.name)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .foregroundStyle(.white)

                Spacer()

                if input.chromaKey.isEnabled {
                    Text("KEY")
                        .font(.system(size: 8, weight: .black, design: .monospaced))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.green.opacity(0.28))
                        .foregroundStyle(.green)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }

                Button(action: onInspect) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Configurar Chroma Key, Cor, PiP ou Título")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(tally == .off ? Color.white.opacity(0.05) : tallyColor.opacity(0.22))

            // Visual Preview Tile (Click = Preview, Double-Click = Cut Direct)
            ZStack {
                tileBackground
                VStack(spacing: 4) {
                    Image(systemName: input.kind.systemImage)
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.85))
                    Text(input.kind.rawValue.uppercased())
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.65))
                    if let titleCfg = input.titleConfig {
                        Text(titleCfg.headline)
                            .font(.system(size: 9, weight: .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .foregroundStyle(.cyan)
                    }
                }
            }
            .frame(height: 76)
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: onCutDirect)
            .onTapGesture(count: 1, perform: onPreview)

            // Bottom Control Strip: QuickPlay + Overlay Channels 1..4 + Delete
            HStack(spacing: 4) {
                Button(action: onQuickPlay) {
                    Text("QP")
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(Color.blue.opacity(0.35))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help("QuickPlay: envia para Preview e faz Fade para Program")

                ForEach(1...4, id: \.self) { ch in
                    let isOn = activeOverlayChannels.contains(ch)
                    Button {
                        onToggleOverlay(ch)
                    } label: {
                        Text("\(ch)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(isOn ? Color.orange : Color.white.opacity(0.09))
                            .foregroundStyle(isOn ? .black : .white)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .help("Alternar Overlay DSK \(ch)")
                }

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .help("Remover entrada")
            }
            .padding(6)
            .background(Color.black.opacity(0.35))
        }
        .background(Color(red: 0.09, green: 0.12, blue: 0.18))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(tallyColor, lineWidth: tally == .off ? 1 : 2)
        )
    }

    @ViewBuilder
    private var tileBackground: some View {
        switch input.kind {
        case .colorBars:
            HStack(spacing: 0) {
                Color(white: 0.75)
                Color.yellow.opacity(0.75)
                Color.cyan.opacity(0.75)
                Color.green.opacity(0.75)
                Color.purple.opacity(0.75)
                Color.red.opacity(0.75)
                Color.blue.opacity(0.75)
            }
            .opacity(0.35)
        case .camera, .captureCard:
            LinearGradient(colors: [Color(red: 0.10, green: 0.16, blue: 0.25), Color.black], startPoint: .top, endPoint: .bottom)
        case .screenCapture:
            LinearGradient(colors: [Color(red: 0.08, green: 0.20, blue: 0.28), Color.black], startPoint: .top, endPoint: .bottom)
        case .title:
            LinearGradient(colors: [Color(red: 0.20, green: 0.10, blue: 0.24), Color.black], startPoint: .top, endPoint: .bottom)
        default:
            Color(red: 0.07, green: 0.09, blue: 0.14)
        }
    }
}

// MARK: - Add Input Sheet (Live Hardware Discovery)

private struct AddInputSheet: View {
    @Bindable var store: SwitcherStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedKind: InputKind = .camera
    @State private var inputName: String = ""
    @State private var sourceIdentifier: String = ""
    @State private var cameras: [CaptureDeviceDescriptor] = []
    @State private var screens: [ScreenTargetDescriptor] = []
    @State private var titleStyle: TitleConfiguration.TemplateStyle = .lowerThirdModern
    @State private var titleHeadline: String = "NOVO TÍTULO AO VIVO"
    @State private var titleSubtitle: String = "SiliconCut Broadcast CG"
    @State private var matteHex: String = "#0F172A"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Adicionar Nova Entrada (Input)")
                    .font(.title3.bold())
                Spacer()
                Button("Fechar") { dismiss() }
            }

            Picker("Tipo de Entrada", selection: $selectedKind) {
                ForEach(InputKind.allCases) { kind in
                    Label(kind.rawValue, systemImage: kind.systemImage).tag(kind)
                }
            }
            .pickerStyle(.menu)

            TextField("Nome da Entrada (ex: CAM 2 — Sony HDMI)", text: $inputName)
                .textFieldStyle(.roundedBorder)

            Group {
                switch selectedKind {
                case .camera, .captureCard:
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Dispositivo Detectado (AVFoundation / UVC / HDMI)")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        if cameras.isEmpty {
                            Text("Nenhuma câmera detectada (usará dispositivo padrão ao conectar).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Picker("Câmera", selection: $sourceIdentifier) {
                                ForEach(cameras) { cam in
                                    Text("\(cam.name)\(cam.isExternal ? " [Externa/HDMI]" : "")").tag(cam.id)
                                }
                            }
                        }
                    }

                case .screenCapture:
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Tela ou Janela (ScreenCaptureKit 60fps)")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        if screens.isEmpty {
                            Text("Captura do Display Principal (conceda permissão de Gravação de Tela no macOS).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Picker("Alvo", selection: $sourceIdentifier) {
                                ForEach(screens) { sc in
                                    Text(sc.title).tag(sc.id)
                                }
                            }
                        }
                    }

                case .mediaFile, .image:
                    HStack {
                        TextField("Caminho do arquivo (.mp4, .mov, .png)", text: $sourceIdentifier)
                            .textFieldStyle(.roundedBorder)
                        Button("Selecionar...") {
                            pickFile()
                        }
                    }

                case .networkStream:
                    TextField("URL do Stream (HLS .m3u8 / RTSP / HTTP)", text: $sourceIdentifier)
                        .textFieldStyle(.roundedBorder)

                case .title:
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Template GC", selection: $titleStyle) {
                            ForEach(TitleConfiguration.TemplateStyle.allCases) { st in
                                Text(st.rawValue).tag(st)
                            }
                        }
                        TextField("Título Principal", text: $titleHeadline)
                            .textFieldStyle(.roundedBorder)
                        TextField("Subtítulo", text: $titleSubtitle)
                            .textFieldStyle(.roundedBorder)
                    }

                case .colorMatte:
                    TextField("Cor Hexadecimal (ex: #0B1221)", text: $matteHex)
                        .textFieldStyle(.roundedBorder)

                case .colorBars:
                    Text("Gerador procedural SMPTE HD 75% renderizado direto na GPU Metal.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }
                Button("Adicionar Entrada") {
                    let titleCfg = selectedKind == .title
                        ? TitleConfiguration(style: titleStyle, headline: titleHeadline, subtitle: titleSubtitle)
                        : nil
                    store.addInput(
                        name: inputName,
                        kind: selectedKind,
                        sourceIdentifier: sourceIdentifier,
                        titleConfig: titleCfg,
                        matteColorHex: matteHex
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 500, height: 370)
        .task {
            cameras = CameraCaptureSource.availableDevices()
            if let firstCam = cameras.first, selectedKind == .camera {
                sourceIdentifier = firstCam.id
            }
            screens = await ScreenCaptureSource.availableTargets()
        }
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = selectedKind == .image
            ? [.png, .jpeg, .tiff]
            : [.mpeg4Movie, .quickTimeMovie, .movie]
        if panel.runModal() == .OK, let url = panel.url {
            sourceIdentifier = url.path
            if inputName.isEmpty {
                inputName = url.deletingPathExtension().lastPathComponent
            }
        }
    }
}

// MARK: - Live Input Inspector Sheet (Chroma Key, Color Grade, Transform/PiP, Title Editor)

private struct InputInspectorSheet: View {
    @State var input: VideoInput
    let onSave: (VideoInput) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Configurações — #\(input.number) \(input.name)")
                    .font(.title3.bold())
                Spacer()
                Button("Aplicar & Fechar") {
                    onSave(input)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }

            TabView {
                // Tab 1: Transform & PiP
                Form {
                    TextField("Nome da Entrada", text: $input.name)
                    sliderRow("Zoom", value: $input.transform.zoom, range: 0.2...3.0)
                    sliderRow("Pan X", value: $input.transform.panX, range: -1.0...1.0)
                    sliderRow("Pan Y", value: $input.transform.panY, range: -1.0...1.0)
                    sliderRow("Rotação (°)", value: $input.transform.rotationDegrees, range: -180...180)
                    sliderRow("Opacidade", value: $input.transform.opacity, range: 0...1.0)
                    sliderRow("Cantos Arredondados (PiP)", value: $input.transform.cornerRadius, range: 0...0.18)
                    Toggle("Espelhar Horizontalmente", isOn: $input.transform.mirrorHorizontal)
                }
                .tabItem { Label("Posição / PiP", systemImage: "crop") }

                // Tab 2: GPU Chroma Key
                Form {
                    Toggle("Ativar Chroma Key (Fundo Verde / Azul em GPU)", isOn: $input.chromaKey.isEnabled)
                    sliderRow("Similaridade", value: $input.chromaKey.similarity, range: 0.05...0.80)
                    sliderRow("Suavização de Bordas", value: $input.chromaKey.smoothness, range: 0.01...0.40)
                    sliderRow("Supressão de Spill (Despill)", value: $input.chromaKey.spillSuppression, range: 0...1.0)
                    HStack {
                        Button("Preset Verde (Chroma)") {
                            input.chromaKey.keyColorRed = 0.05
                            input.chromaKey.keyColorGreen = 0.78
                            input.chromaKey.keyColorBlue = 0.18
                        }
                        Button("Preset Azul") {
                            input.chromaKey.keyColorRed = 0.06
                            input.chromaKey.keyColorGreen = 0.22
                            input.chromaKey.keyColorBlue = 0.85
                        }
                    }
                }
                .tabItem { Label("Chroma Key", systemImage: "wand.and.stars") }

                // Tab 3: Color Grading
                Form {
                    sliderRow("Exposição (EV)", value: $input.colorGrade.exposure, range: -2.0...2.0)
                    sliderRow("Contraste", value: $input.colorGrade.contrast, range: 0.5...2.0)
                    sliderRow("Saturação", value: $input.colorGrade.saturation, range: 0.0...2.0)
                    sliderRow("Temperatura", value: $input.colorGrade.temperature, range: -1.0...1.0)
                    sliderRow("Gamma", value: $input.colorGrade.gamma, range: 0.5...2.0)
                    Button("Resetar Cor") { input.colorGrade = ColorGradeSettings() }
                }
                .tabItem { Label("Cor", systemImage: "paintpalette") }

                // Tab 4: Live Title / Scoreboard Editor (if Title input)
                if input.kind == .title {
                    Form {
                        Picker("Modelo", selection: Binding(
                            get: { input.titleConfig?.style ?? .lowerThirdModern },
                            set: { newVal in
                                var cfg = input.titleConfig ?? TitleConfiguration()
                                cfg.style = newVal
                                input.titleConfig = cfg
                            }
                        )) {
                            ForEach(TitleConfiguration.TemplateStyle.allCases) { st in
                                Text(st.rawValue).tag(st)
                            }
                        }

                        TextField("Título / Manchete", text: Binding(
                            get: { input.titleConfig?.headline ?? "" },
                            set: { newVal in
                                var cfg = input.titleConfig ?? TitleConfiguration()
                                cfg.headline = newVal
                                input.titleConfig = cfg
                            }
                        ))

                        TextField("Subtítulo / Crédito", text: Binding(
                            get: { input.titleConfig?.subtitle ?? "" },
                            set: { newVal in
                                var cfg = input.titleConfig ?? TitleConfiguration()
                                cfg.subtitle = newVal
                                input.titleConfig = cfg
                            }
                        ))

                        if input.titleConfig?.style == .scoreboard {
                            HStack {
                                TextField("Time A", text: Binding(
                                    get: { input.titleConfig?.teamHome ?? "BRA" },
                                    set: { input.titleConfig?.teamHome = $0 }
                                ))
                                Stepper("Gols A: \(input.titleConfig?.scoreHome ?? 0)", value: Binding(
                                    get: { input.titleConfig?.scoreHome ?? 0 },
                                    set: { input.titleConfig?.scoreHome = $0 }
                                ), in: 0...99)
                            }
                            HStack {
                                TextField("Time B", text: Binding(
                                    get: { input.titleConfig?.teamAway ?? "ARG" },
                                    set: { input.titleConfig?.teamAway = $0 }
                                ))
                                Stepper("Gols B: \(input.titleConfig?.scoreAway ?? 0)", value: Binding(
                                    get: { input.titleConfig?.scoreAway ?? 0 },
                                    set: { input.titleConfig?.scoreAway = $0 }
                                ), in: 0...99)
                            }
                        }
                    }
                    .tabItem { Label("GC / Título", systemImage: "textformat") }
                }
            }
            .onChange(of: input) { _, newValue in
                onSave(newValue)
            }
        }
        .padding(18)
        .frame(width: 560, height: 420)
    }

    private func sliderRow(_ title: String, value: Binding<Float>, range: ClosedRange<Float>) -> some View {
        HStack {
            Text(title)
                .frame(width: 170, alignment: .leading)
            Slider(value: value, in: range)
            Text(String(format: "%.2f", value.wrappedValue))
                .font(.system(.caption, design: .monospaced))
                .frame(width: 48, alignment: .trailing)
        }
    }
}
