import SwiftUI
import SiliconCutCore
import SiliconCutEngine

@main
struct SiliconCutApp: App {
    @State private var controller = ProductionController()

    var body: some Scene {
        WindowGroup("SiliconCut Studio — Apple Silicon Broadcast Switcher") {
            StudioMainView(controller: controller)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1200, minHeight: 740)
                .onAppear {
                    controller.start()
                }
                .onDisappear {
                    controller.stop()
                }
        }
        .windowStyle(.titleBar)
        .commands {
            CommandMenu("Switcher") {
                Button("Cut (Corte Seco)") {
                    controller.store.cut()
                }
                .keyboardShortcut(.space, modifiers: [])

                Button("Fade (Fusão)") {
                    controller.store.triggerTransition(type: .fade)
                }
                .keyboardShortcut(.return, modifiers: [])

                Button("Wipe Left") {
                    controller.store.triggerTransition(type: .wipeLeft)
                }
                .keyboardShortcut("w", modifiers: [.command, .shift])

                Button("Slide") {
                    controller.store.triggerTransition(type: .slideLeft)
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])

                Divider()

                Button("Fade to Black (FTB)") {
                    controller.store.toggleFadeToBlack()
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])

                Button("Limpar Todos os Overlays") {
                    controller.store.clearAllOverlays()
                }
                .keyboardShortcut(.escape, modifiers: [.command])

                Divider()

                ForEach(1...9, id: \.self) { num in
                    Button("Preview Entrada #\(num)") {
                        if let inp = controller.store.input(byNumber: num) {
                            controller.store.setPreview(inputID: inp.id)
                        }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(num)")), modifiers: [.command])
                }
            }

            CommandMenu("Saídas") {
                Button(controller.store.telemetry.isRecording ? "Parar Gravação" : "Iniciar Gravação") {
                    controller.toggleRecording()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Button(controller.store.telemetry.isStreaming ? "Parar Transmissão" : "Iniciar Transmissão RTMP") {
                    controller.toggleStreaming()
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button("Alternar Saída Externa HDMI") {
                    controller.toggleExternalDisplay()
                }
                .keyboardShortcut("f", modifiers: [.command, .option])
            }
        }
    }
}
