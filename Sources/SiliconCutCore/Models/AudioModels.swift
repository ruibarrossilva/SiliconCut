import Foundation

/// Audio routing buses matching vMix's Master + Bus A + Bus B architecture.
public enum AudioBus: String, Codable, CaseIterable, Sendable, Identifiable {
    case master = "M"
    case busA = "A"
    case busB = "B"

    public var id: String { rawValue }
}

/// Per-input audio mixer strip state.
public struct AudioChannelState: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID                    // Matches VideoInput.id
    public var label: String
    public var gainLinear: Float = 0.85    // 0.0 ... 1.5 (1.0 = 0 dB, 1.5 = +3.5 dB)
    public var pan: Float = 0.0            // -1.0 (L) ... 1.0 (R)
    public var isMuted: Bool = false
    public var isSolo: Bool = false
    public var audioFollowVideo: Bool = true
    public var delayMs: Int = 0            // 0 ... 500 ms lip-sync compensation
    public var routeMaster: Bool = true
    public var routeBusA: Bool = false
    public var routeBusB: Bool = false
    public var peakLeftDB: Float = -60.0
    public var peakRightDB: Float = -60.0

    public init(
        id: UUID,
        label: String,
        gainLinear: Float = 0.85,
        pan: Float = 0.0,
        isMuted: Bool = false,
        isSolo: Bool = false,
        audioFollowVideo: Bool = true,
        delayMs: Int = 0,
        routeMaster: Bool = true,
        routeBusA: Bool = false,
        routeBusB: Bool = false,
        peakLeftDB: Float = -60.0,
        peakRightDB: Float = -60.0
    ) {
        self.id = id
        self.label = label
        self.gainLinear = gainLinear
        self.pan = pan
        self.isMuted = isMuted
        self.isSolo = isSolo
        self.audioFollowVideo = audioFollowVideo
        self.delayMs = delayMs
        self.routeMaster = routeMaster
        self.routeBusA = routeBusA
        self.routeBusB = routeBusB
        self.peakLeftDB = peakLeftDB
        self.peakRightDB = peakRightDB
    }

    /// Converts linear fader position to dB readout.
    public var gainDB: Float {
        guard gainLinear > 0.0001 else { return -60.0 }
        return max(-60.0, 20.0 * log10(gainLinear))
    }
}

/// Master output bus state.
public struct MasterAudioState: Codable, Equatable, Sendable {
    public var gainLinear: Float = 1.0
    public var isMuted: Bool = false
    public var limiterEnabled: Bool = true
    public var peakLeftDB: Float = -60.0
    public var peakRightDB: Float = -60.0

    public init(
        gainLinear: Float = 1.0,
        isMuted: Bool = false,
        limiterEnabled: Bool = true,
        peakLeftDB: Float = -60.0,
        peakRightDB: Float = -60.0
    ) {
        self.gainLinear = gainLinear
        self.isMuted = isMuted
        self.limiterEnabled = limiterEnabled
        self.peakLeftDB = peakLeftDB
        self.peakRightDB = peakRightDB
    }
}
