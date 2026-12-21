import SwiftUI
import SiliconCutCore

/// Central vMix-style broadcast transition deck with Cut, Fade, Wipe, Slide, Zoom, FTB,
/// duration selector, and a tactile vertical T-Bar fader.
struct TransitionBarView: View {
    @Bindable var store: SwitcherStore

    private let durations = [250, 500, 750, 1000, 1500]

    var body: some View {
        VStack(spacing: 8) {
            // Primary CUT Button
            Button {
                store.cut()
            } label: {
                Text("CUT")
                    .font(.system(size: 13, weight: .black, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color(red: 0.85, green: 0.18, blue: 0.20))
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("Corte Seco Instantâneo (Espaço)")

            // Auto Transition Buttons
            VStack(spacing: 5) {
                transitionButton("FADE", type: .fade, tint: Color(red: 0.16, green: 0.44, blue: 0.88))
                transitionButton("WIPE", type: .wipeLeft, tint: Color(red: 0.20, green: 0.27, blue: 0.38))
                transitionButton("SLIDE", type: .slideLeft, tint: Color(red: 0.20, green: 0.27, blue: 0.38))
                transitionButton("ZOOM", type: .zoom, tint: Color(red: 0.20, green: 0.27, blue: 0.38))
                transitionButton("DIP", type: .dipToBlack, tint: Color(red: 0.20, green: 0.27, blue: 0.38))
            }

            // Duration Picker
            Picker("", selection: $store.transition.durationMs) {
                ForEach(durations, id: \.self) { ms in
                    Text("\(ms)ms").tag(ms)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)

            // Vertical Broadcast T-Bar Fader
            VStack(spacing: 4) {
                Text("T-BAR")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)

                TBarFaderView(
                    value: Binding(
                        get: { Double(store.transition.progress) },
                        set: { store.setTBarProgress(Float($0)) }
                    )
                )
                .frame(width: 44, height: 112)

                Text("\(Int(store.transition.progress * 100))%")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)

            // Fade To Black (FTB)
            Button {
                store.toggleFadeToBlack()
            } label: {
                Text("FTB")
                    .font(.system(size: 12, weight: .heavy, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(store.transition.fadeToBlackActive ? Color.orange : Color(white: 0.18))
                    .foregroundStyle(store.transition.fadeToBlackActive ? .black : .white)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("Fade To Black (Shift+Cmd+B)")
        }
        .padding(8)
        .frame(width: 112)
        .background(Color(red: 0.08, green: 0.10, blue: 0.15))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func transitionButton(_ label: String, type: TransitionType, tint: Color) -> some View {
        let isActive = store.transition.isTransitioning && store.transition.activeType == type
        return Button {
            store.triggerTransition(type: type)
        } label: {
            Text(label)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(isActive ? Color.cyan : tint)
                .foregroundStyle(isActive ? .black : .white)
                .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
    }
}

/// Custom vertical broadcast T-Bar fader handle with drag interaction.
private struct TBarFaderView: View {
    @Binding var value: Double

    var body: some View {
        GeometryReader { geo in
            let trackH = max(20, geo.size.height - 20)
            let handleY = CGFloat(value) * trackH + 10

            ZStack {
                // Rail groove
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.black.opacity(0.75))
                    .frame(width: 8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(Color.white.opacity(0.15), lineWidth: 1)
                    )

                // Progress fill
                VStack {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.cyan.opacity(0.65))
                        .frame(width: 4, height: max(0, handleY - 10))
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)

                // Metallic T-Bar Handle
                RoundedRectangle(cornerRadius: 4)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.78), Color(white: 0.42), Color(white: 0.65)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 38, height: 18)
                    .overlay(
                        Rectangle()
                            .fill(Color.black.opacity(0.5))
                            .frame(height: 2)
                    )
                    .shadow(color: .black.opacity(0.6), radius: 3, y: 2)
                    .position(x: geo.size.width / 2, y: handleY)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let normalized = (gesture.location.y - 10) / trackH
                        value = min(1.0, max(0.0, Double(normalized)))
                    }
            )
        }
    }
}
