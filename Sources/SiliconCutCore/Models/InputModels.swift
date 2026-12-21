import Foundation
import simd

/// Represents the tally state of an input in the broadcast switcher.
public enum TallyState: String, Codable, Sendable, Equatable {
    case off
    case preview
    case program
    case overlay
}

/// Supported live video input types inspired by vMix.
public enum InputKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case camera = "Camera"
    case captureCard = "Capture Card"
    case mediaFile = "Media File"
    case screenCapture = "Screen Capture"
    case image = "Image"
    case title = "Title / GC"
    case colorBars = "SMPTE Bars"
    case colorMatte = "Color Matte"
    case networkStream = "Network Stream"

    public var id: String { rawValue }

    public var category: InputCategory {
        switch self {
        case .camera, .captureCard: return .cameras
        case .mediaFile, .image, .networkStream: return .media
        case .screenCapture: return .screens
        case .title: return .titles
        case .colorBars, .colorMatte: return .utilities
        }
    }

    public var systemImage: String {
        switch self {
        case .camera: return "video.fill"
        case .captureCard: return "cable.connector.horizontal"
        case .mediaFile: return "film"
        case .screenCapture: return "display"
        case .image: return "photo"
        case .title: return "text.below.photo"
        case .colorBars: return "tv.inset.filled"
        case .colorMatte: return "rectangle.fill"
        case .networkStream: return "antenna.radiowaves.left.and.right"
        }
    }
}

/// Filter tabs along the bottom input deck.
public enum InputCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case all = "All"
    case cameras = "Cameras"
    case media = "Media"
    case screens = "Screens"
    case titles = "Titles"
    case utilities = "Utilities"

    public var id: String { rawValue }
}

/// 2D transform, crop, and PiP framing parameters for an input or layer.
public struct InputTransform: Codable, Equatable, Sendable {
    public var panX: Float = 0.0        // Normalized -1.0 ... 1.0
    public var panY: Float = 0.0        // Normalized -1.0 ... 1.0
    public var zoom: Float = 1.0        // 0.1 ... 4.0
    public var rotationDegrees: Float = 0.0
    public var cropLeft: Float = 0.0    // 0.0 ... 0.5
    public var cropRight: Float = 0.0
    public var cropTop: Float = 0.0
    public var cropBottom: Float = 0.0
    public var opacity: Float = 1.0     // 0.0 ... 1.0
    public var cornerRadius: Float = 0.0 // Normalized 0.0 ... 0.2
    public var mirrorHorizontal: Bool = false

    public init(
        panX: Float = 0,
        panY: Float = 0,
        zoom: Float = 1,
        rotationDegrees: Float = 0,
        cropLeft: Float = 0,
        cropRight: Float = 0,
        cropTop: Float = 0,
        cropBottom: Float = 0,
        opacity: Float = 1,
        cornerRadius: Float = 0,
        mirrorHorizontal: Bool = false
    ) {
        self.panX = panX
        self.panY = panY
        self.zoom = zoom
        self.rotationDegrees = rotationDegrees
        self.cropLeft = cropLeft
        self.cropRight = cropRight
        self.cropTop = cropTop
        self.cropBottom = cropBottom
        self.opacity = opacity
        self.cornerRadius = cornerRadius
        self.mirrorHorizontal = mirrorHorizontal
    }
}

/// Real-time GPU Chroma Key settings (Green/Blue screen).
public struct ChromaKeySettings: Codable, Equatable, Sendable {
    public var isEnabled: Bool = false
    public var keyColorRed: Float = 0.05
    public var keyColorGreen: Float = 0.78
    public var keyColorBlue: Float = 0.18
    public var similarity: Float = 0.36
    public var smoothness: Float = 0.12
    public var spillSuppression: Float = 0.45

    public init(
        isEnabled: Bool = false,
        keyColorRed: Float = 0.05,
        keyColorGreen: Float = 0.78,
        keyColorBlue: Float = 0.18,
        similarity: Float = 0.36,
        smoothness: Float = 0.12,
        spillSuppression: Float = 0.45
    ) {
        self.isEnabled = isEnabled
        self.keyColorRed = keyColorRed
        self.keyColorGreen = keyColorGreen
        self.keyColorBlue = keyColorBlue
        self.similarity = similarity
        self.smoothness = smoothness
        self.spillSuppression = spillSuppression
    }

    public var keyColorSIMD: SIMD3<Float> {
        SIMD3<Float>(keyColorRed, keyColorGreen, keyColorBlue)
    }
}

/// Real-time GPU Color Correction parameters.
public struct ColorGradeSettings: Codable, Equatable, Sendable {
    public var exposure: Float = 0.0       // -2.0 ... 2.0 EV
    public var contrast: Float = 1.0       // 0.5 ... 2.0
    public var saturation: Float = 1.0     // 0.0 ... 2.0
    public var temperature: Float = 0.0    // -1.0 (cool) ... 1.0 (warm)
    public var gamma: Float = 1.0          // 0.5 ... 2.0

    public init(
        exposure: Float = 0,
        contrast: Float = 1,
        saturation: Float = 1,
        temperature: Float = 0,
        gamma: Float = 1
    ) {
        self.exposure = exposure
        self.contrast = contrast
        self.saturation = saturation
        self.temperature = temperature
        self.gamma = gamma
    }
}

/// Configuration for Title / Lower-Third graphic inputs.
public struct TitleConfiguration: Codable, Equatable, Sendable {
    public enum TemplateStyle: String, Codable, CaseIterable, Sendable, Identifiable {
        case lowerThirdModern = "Lower Third — Modern"
        case lowerThirdBreaking = "Lower Third — Breaking"
        case centerHeadline = "Center Headline"
        case cornerBug = "Corner Bug / Live Tag"
        case scoreboard = "Sports Scoreboard"

        public var id: String { rawValue }
    }

    public var style: TemplateStyle = .lowerThirdModern
    public var headline: String = "AO VIVO • ESTÚDIO APPLE SILICON"
    public var subtitle: String = "SiliconCut Broadcast Switcher • Metal 60fps"
    public var accentHex: String = "#E53935"
    public var scoreHome: Int = 2
    public var scoreAway: Int = 1
    public var teamHome: String = "BRA"
    public var teamAway: String = "ARG"

    public init(
        style: TemplateStyle = .lowerThirdModern,
        headline: String = "AO VIVO • ESTÚDIO APPLE SILICON",
        subtitle: String = "SiliconCut Broadcast Switcher • Metal 60fps",
        accentHex: String = "#E53935",
        scoreHome: Int = 2,
        scoreAway: Int = 1,
        teamHome: String = "BRA",
        teamAway: String = "ARG"
    ) {
        self.style = style
        self.headline = headline
        self.subtitle = subtitle
        self.accentHex = accentHex
        self.scoreHome = scoreHome
        self.scoreAway = scoreAway
        self.teamHome = teamHome
        self.teamAway = teamAway
    }
}

/// MultiView / Picture-in-Picture sub-layer attached to a composite input (vMix MultiView style).
public struct MultiViewLayer: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID = UUID()
    public var sourceInputID: UUID
    public var transform: InputTransform
    public var isEnabled: Bool = true

    public init(id: UUID = UUID(), sourceInputID: UUID, transform: InputTransform, isEnabled: Bool = true) {
        self.id = id
        self.sourceInputID = sourceInputID
        self.transform = transform
        self.isEnabled = isEnabled
    }
}

/// Media playback transport state for DDR/File inputs.
public struct MediaPlaybackState: Codable, Equatable, Sendable {
    public var isPlaying: Bool = false
    public var isLooping: Bool = true
    public var autoPlayOnTransition: Bool = true
    public var autoRestartOnTransition: Bool = true
    public var currentTimeSeconds: Double = 0
    public var durationSeconds: Double = 0

    public init(
        isPlaying: Bool = false,
        isLooping: Bool = true,
        autoPlayOnTransition: Bool = true,
        autoRestartOnTransition: Bool = true,
        currentTimeSeconds: Double = 0,
        durationSeconds: Double = 0
    ) {
        self.isPlaying = isPlaying
        self.isLooping = isLooping
        self.autoPlayOnTransition = autoPlayOnTransition
        self.autoRestartOnTransition = autoRestartOnTransition
        self.currentTimeSeconds = currentTimeSeconds
        self.durationSeconds = durationSeconds
    }
}

/// Complete representation of a video/graphic source inside SiliconCut.
public struct VideoInput: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var number: Int
    public var name: String
    public var kind: InputKind
    public var sourceIdentifier: String      // Device uniqueID, file path, displayID, or URL
    public var matteColorHex: String = "#121722"
    public var transform: InputTransform = InputTransform()
    public var chromaKey: ChromaKeySettings = ChromaKeySettings()
    public var colorGrade: ColorGradeSettings = ColorGradeSettings()
    public var titleConfig: TitleConfiguration? = nil
    public var mediaState: MediaPlaybackState? = nil
    public var multiViewLayers: [MultiViewLayer] = []
    public var hasAudio: Bool = true
    public var isOnline: Bool = true

    public init(
        id: UUID = UUID(),
        number: Int,
        name: String,
        kind: InputKind,
        sourceIdentifier: String = "",
        matteColorHex: String = "#121722",
        transform: InputTransform = InputTransform(),
        chromaKey: ChromaKeySettings = ChromaKeySettings(),
        colorGrade: ColorGradeSettings = ColorGradeSettings(),
        titleConfig: TitleConfiguration? = nil,
        mediaState: MediaPlaybackState? = nil,
        multiViewLayers: [MultiViewLayer] = [],
        hasAudio: Bool = true,
        isOnline: Bool = true
    ) {
        self.id = id
        self.number = number
        self.name = name
        self.kind = kind
        self.sourceIdentifier = sourceIdentifier
        self.matteColorHex = matteColorHex
        self.transform = transform
        self.chromaKey = chromaKey
        self.colorGrade = colorGrade
        self.titleConfig = titleConfig
        self.mediaState = mediaState
        self.multiViewLayers = multiViewLayers
        self.hasAudio = hasAudio
        self.isOnline = isOnline
    }
}
