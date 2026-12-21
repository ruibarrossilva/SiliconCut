import Foundation

/// Broadcast transition algorithms executed directly on the Apple Silicon GPU via Metal shaders.
public enum TransitionType: String, Codable, CaseIterable, Sendable, Identifiable {
    case cut = "Cut"
    case fade = "Fade"
    case wipeLeft = "Wipe Left"
    case wipeRight = "Wipe Right"
    case slideLeft = "Slide"
    case zoom = "Zoom"
    case dipToBlack = "Dip Black"

    public var id: String { rawValue }

    /// Integer code mapped directly into Metal transition uniforms.
    public var shaderCode: Int32 {
        switch self {
        case .cut: return 0
        case .fade: return 1
        case .wipeLeft: return 2
        case .wipeRight: return 3
        case .slideLeft: return 4
        case .zoom: return 5
        case .dipToBlack: return 6
        }
    }
}

/// Live state of an active PVW -> PGM transition (auto or manual T-Bar).
public struct TransitionState: Codable, Equatable, Sendable {
    public var activeType: TransitionType = .fade
    public var durationMs: Int = 500
    public var progress: Float = 0.0       // 0.0 (full PGM) ... 1.0 (full PVW)
    public var isTransitioning: Bool = false
    public var isManualTBar: Bool = false
    public var fadeToBlackActive: Bool = false
    public var fadeToBlackProgress: Float = 0.0

    public init(
        activeType: TransitionType = .fade,
        durationMs: Int = 500,
        progress: Float = 0.0,
        isTransitioning: Bool = false,
        isManualTBar: Bool = false,
        fadeToBlackActive: Bool = false,
        fadeToBlackProgress: Float = 0.0
    ) {
        self.activeType = activeType
        self.durationMs = durationMs
        self.progress = progress
        self.isTransitioning = isTransitioning
        self.isManualTBar = isManualTBar
        self.fadeToBlackActive = fadeToBlackActive
        self.fadeToBlackProgress = fadeToBlackProgress
    }
}

/// Independent Downstream Keyer / Overlay channel (vMix supports Overlays 1..4).
public struct OverlayChannelState: Identifiable, Codable, Equatable, Sendable {
    public let id: Int                     // 1, 2, 3, or 4
    public var inputID: UUID?
    public var isVisible: Bool = false
    public var opacity: Float = 0.0        // Smoothly animated 0 -> 1 on Air
    public var transitionDurationMs: Int = 350

    public init(
        id: Int,
        inputID: UUID? = nil,
        isVisible: Bool = false,
        opacity: Float = 0.0,
        transitionDurationMs: Int = 350
    ) {
        self.id = id
        self.inputID = inputID
        self.isVisible = isVisible
        self.opacity = opacity
        self.transitionDurationMs = transitionDurationMs
    }
}
