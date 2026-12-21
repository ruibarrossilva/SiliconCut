import SwiftUI
import SiliconCutCore

/// Docked broadcast Audio Mixer panel (vMix style) with per-input channel strips,
/// AFV (Audio Follow Video), Mute, Solo, Bus A/B routing, stereo LED VU meters, and Master bus.
struct AudioMixerView: View {
    @Bindable var store: SwitcherStore

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Image(systemName: "slider.vertical.3")
                    .foregroundStyle(.cyan)
                Text("AUDIO MIXER")
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                Spacer()
                Text("48 kHz")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.04))

            Divider()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 8) {
                    // Master Bus Strip (always pinned first on left of mixer)
                    MasterStripView(master: $store.masterAudio)

                    Divider()
                        .frame(height: 230)

                    // Per-Input Channel Strips
                    ForEach($store.audioChannels) { $channel in
                        ChannelStripView(
                            channel: $channel,
                            isOnAir: store.programInputID == channel.id
                        )
                    }
                }
                .padding(8)
            }
        }
        .background(Color(red: 0.07, green: 0.09, blue: 0.13))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}

private struct MasterStripView: View {
    @Binding var master: MasterAudioState

    var body: some View {
        VStack(spacing: 6) {
            Text("MASTER")
                .font(.system(size: 10, weight: .black, design: .monospaced))
                .foregroundStyle(.orange)

            HStack(spacing: 6) {
                VerticalFaderSlider(value: $master.gainLinear, range: 0...1.5, accent: .orange)
                    .frame(width: 22, height: 132)
                StereoVUMeterView(leftDB: master.peakLeftDB, rightDB: master.peakRightDB)
                    .frame(width: 14, height: 132)
            }

            let db = master.gainLinear > 0.001 ? 20.0 * log10(master.gainLinear) : -60.0
            Text(String(format: "%+.1f dB", db))
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)

            Button {
                master.isMuted.toggle()
            } label: {
                Text(master.isMuted ? "MUTED" : "ON AIR")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(master.isMuted ? Color.red : Color.green.opacity(0.8))
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)

            Toggle("LIM", isOn: $master.limiterEnabled)
                .toggleStyle(.button)
                .controlSize(.mini)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
        }
        .padding(6)
        .frame(width: 74)
        .background(Color.orange.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

private struct ChannelStripView: View {
    @Binding var channel: AudioChannelState
    let isOnAir: Bool

    var body: some View {
        VStack(spacing: 5) {
            Text(channel.label)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(isOnAir ? .white : .secondary)

            HStack(spacing: 5) {
                VerticalFaderSlider(value: $channel.gainLinear, range: 0...1.5, accent: .cyan)
                    .frame(width: 22, height: 120)
                StereoVUMeterView(leftDB: channel.peakLeftDB, rightDB: channel.peakRightDB)
                    .frame(width: 12, height: 120)
            }

            Text(String(format: "%+.0f dB", channel.gainDB))
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)

            // M / S / AFV Controls
            HStack(spacing: 3) {
                miniToggle("M", active: channel.isMuted, activeColor: .red) {
                    channel.isMuted.toggle()
                }
                miniToggle("S", active: channel.isSolo, activeColor: .yellow) {
                    channel.isSolo.toggle()
                }
                miniToggle("AFV", active: channel.audioFollowVideo, activeColor: .green) {
                    channel.audioFollowVideo.toggle()
                }
            }

            // Bus Routing M / A / B
            HStack(spacing: 3) {
                miniToggle("M", active: channel.routeMaster, activeColor: .orange) {
                    channel.routeMaster.toggle()
                }
                miniToggle("A", active: channel.routeBusA, activeColor: .blue) {
                    channel.routeBusA.toggle()
                }
                miniToggle("B", active: channel.routeBusB, activeColor: .purple) {
                    channel.routeBusB.toggle()
                }
            }
        }
        .padding(6)
        .frame(width: 78)
        .background(Color.white.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isOnAir ? Color.green.opacity(0.45) : Color.white.opacity(0.06), lineWidth: 1)
        )
    }

    private func miniToggle(_ title: String, active: Bool, activeColor: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 8, weight: .heavy, design: .monospaced))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .background(active ? activeColor : Color.white.opacity(0.1))
                .foregroundStyle(active && activeColor == .yellow ? .black : .white)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(.plain)
    }
}

/// Broadcast LED-segmented stereo peak VU meter (-60 dBFS to 0 dBFS).
struct StereoVUMeterView: View {
    let leftDB: Float
    let rightDB: Float

    private let segmentCount = 16

    var body: some View {
        HStack(spacing: 2) {
            meterColumn(db: leftDB)
            meterColumn(db: rightDB)
        }
    }

    private func meterColumn(db: Float) -> some View {
        let normalized = Double(max(0, min(1, (db + 60.0) / 60.0)))
        let litCount = Int(round(normalized * Double(segmentCount)))

        return VStack(spacing: 1.5) {
            ForEach((0..<segmentCount).reversed(), id: \.self) { idx in
                let isLit = idx < litCount
                let color: Color = idx >= 13 ? .red : (idx >= 10 ? .yellow : .green)
                RoundedRectangle(cornerRadius: 1)
                    .fill(isLit ? color : color.opacity(0.14))
            }
        }
    }
}

/// Custom vertical broadcast audio fader.
private struct VerticalFaderSlider: View {
    @Binding var value: Float
    let range: ClosedRange<Float>
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            let h = max(16, geo.size.height - 14)
            let norm = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let yPos = (1.0 - norm) * h + 7

            ZStack {
                Capsule()
                    .fill(Color.black.opacity(0.75))
                    .frame(width: 4)
                VStack {
                    Spacer(minLength: 0)
                    Capsule()
                        .fill(accent.opacity(0.75))
                        .frame(width: 4, height: max(0, geo.size.height - yPos - 7))
                }
                .padding(.vertical, 7)

                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(white: 0.82))
                    .frame(width: 18, height: 10)
                    .overlay(Rectangle().fill(Color.black.opacity(0.5)).frame(height: 1.5))
                    .position(x: geo.size.width / 2, y: yPos)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let t = 1.0 - min(1.0, max(0.0, (g.location.y - 7) / h))
                        value = range.lowerBound + Float(t) * (range.upperBound - range.lowerBound)
                    }
            )
        }
    }
}
