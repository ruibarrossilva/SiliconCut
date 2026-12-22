import SwiftUI
import MetalKit
import SiliconCutCore
import SiliconCutEngine

/// Which master bus a MonitorCanvasView displays.
enum MonitorBus {
    case preview
    case program
}

/// Live 60fps Metal-backed broadcast monitor view with tally bar, safe area guides, and audio overlay.
struct MonitorCanvasView: View {
    let title: String
    let inputName: String
    let bus: MonitorBus
    let compositor: MetalCompositor?
    let showSafeGuides: Bool
    let isFTBActive: Bool

    private var tallyColor: Color {
        switch bus {
        case .preview: return Color(red: 0.13, green: 0.77, blue: 0.37) // Broadcast Preview Green
        case .program: return Color(red: 0.94, green: 0.27, blue: 0.27) // Broadcast Program Red
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Tally Header Bar
            HStack(spacing: 8) {
                Circle()
                    .fill(tallyColor)
                    .frame(width: 9, height: 9)
                Text(title)
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .foregroundStyle(tallyColor)
                Text("•")
                    .foregroundStyle(.secondary)
                Text(inputName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer()
                if bus == .program && isFTBActive {
                    Text("FTB ACTIVE")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange)
                        .foregroundStyle(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tallyColor.opacity(0.14))

            // 16:9 Live Metal Surface
            ZStack {
                if let compositor {
                    MetalMonitorRepresentable(compositor: compositor, bus: bus)
                } else {
                    Color.black
                    Text("GPU Metal Indisponível")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if showSafeGuides {
                    SafeAreaGuidesOverlay()
                        .allowsHitTesting(false)
                }
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .background(Color.black)
        }
        .background(Color(red: 0.06, green: 0.08, blue: 0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(tallyColor.opacity(bus == .program ? 0.9 : 0.65), lineWidth: 2)
        )
    }
}

/// Broadcast Action-Safe (90%) and Title-Safe (80%) reticle overlay.
private struct SafeAreaGuidesOverlay: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                // 90% Action Safe
                Rectangle()
                    .stroke(Color.white.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                    .frame(width: w * 0.90, height: h * 0.90)
                // 80% Title Safe
                Rectangle()
                    .stroke(Color.cyan.opacity(0.32), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .frame(width: w * 0.80, height: h * 0.80)
                // Center Crosshair
                Path { p in
                    p.move(to: CGPoint(x: w / 2 - 10, y: h / 2))
                    p.addLine(to: CGPoint(x: w / 2 + 10, y: h / 2))
                    p.move(to: CGPoint(x: w / 2, y: h / 2 - 10))
                    p.addLine(to: CGPoint(x: w / 2, y: h / 2 + 10))
                }
                .stroke(Color.white.opacity(0.35), lineWidth: 1)
            }
            .frame(width: w, height: h)
        }
    }
}

/// NSViewRepresentable hosting a 60fps MTKView reading directly from MetalCompositor.
private struct MetalMonitorRepresentable: NSViewRepresentable {
    let compositor: MetalCompositor
    let bus: MonitorBus

    func makeCoordinator() -> Coordinator {
        Coordinator(compositor: compositor, bus: bus)
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: compositor.device)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = false
        view.preferredFramesPerSecond = 60
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.bus = bus
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let compositor: MetalCompositor
        var bus: MonitorBus

        init(compositor: MetalCompositor, bus: MonitorBus) {
            self.compositor = compositor
            self.bus = bus
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard view.drawableSize.width > 0,
                  view.drawableSize.height > 0,
                  let drawable = view.currentDrawable else { return }
            let sourceTex = (bus == .preview)
                ? compositor.latestPreviewTexture
                : compositor.latestProgramTexture
            guard let sourceTex else { return }
            compositor.present(texture: sourceTex, to: drawable)
        }
    }
}
