import SwiftUI
import AppKit
import SiliconCutCore
import SiliconCutEngine

/// Proper macOS application delegate ensuring SiliconCut launches as a regular foreground
/// desktop application with Dock icon, Menu Bar, and clean shutdown behavior.
@MainActor
final class SiliconCutAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.writeDiagnostic("SiliconCut v1.2.0 launched on \(ProcessInfo.processInfo.operatingSystemVersionString)")
        NSSetUncaughtExceptionHandler { exception in
            SiliconCutAppDelegate.writeDiagnostic("UNCAUGHT EXCEPTION: \(exception.name.rawValue) — \(exception.reason ?? "")\n\(exception.callStackSymbols.joined(separator: "\n"))")
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    nonisolated static func writeDiagnostic(_ message: String) {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/SiliconCut", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let logFile = dir.appendingPathComponent("launch.log")
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n"
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: logFile.path),
               let fh = try? FileHandle(forWritingTo: logFile) {
                _ = try? fh.seekToEnd()
                try? fh.write(contentsOf: data)
                try? fh.close()
            } else {
                try? data.write(to: logFile)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }
}

@main
struct SiliconCutApp: App {
    @NSApplicationDelegateAdaptor(SiliconCutAppDelegate.self) private var appDelegate
    @State private var controller = ProductionController()

    var body: some Scene {
        WindowGroup("SiliconCut Studio — Apple Silicon Broadcast Switcher") {
            StudioMainView(controller: controller)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1180, minHeight: 720)
                .onAppear {
                    appDelegate.onTerminate = { [weak controller] in
                        controller?.stop()
                    }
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

            CommandMenu("Dispositivos") {
                Button("Autorizar Câmera, Microfone e Tela") {
                    controller.requestDevicePermissionsAndReconnect()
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
