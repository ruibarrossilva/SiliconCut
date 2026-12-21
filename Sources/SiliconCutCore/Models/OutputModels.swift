import Foundation

/// Standard broadcast production resolutions.
public enum VideoResolution: String, Codable, CaseIterable, Sendable, Identifiable {
    case hd720 = "1280x720 (720p)"
    case fullHD1080 = "1920x1080 (1080p)"
    case uhd4K = "3840x2160 (4K UHD)"
    case vertical1080 = "1080x1920 (9:16 Vertical)"

    public var id: String { rawValue }

    public var width: Int {
        switch self {
        case .hd720: return 1280
        case .fullHD1080: return 1920
        case .uhd4K: return 3840
        case .vertical1080: return 1080
        }
    }

    public var height: Int {
        switch self {
        case .hd720: return 720
        case .fullHD1080: return 1080
        case .uhd4K: return 2160
        case .vertical1080: return 1920
        }
    }
}

/// Supported master frame rates.
public enum FrameRate: Double, Codable, CaseIterable, Sendable, Identifiable {
    case fps24 = 24.0
    case fps2997 = 29.97
    case fps30 = 30.0
    case fps50 = 50.0
    case fps5994 = 59.94
    case fps60 = 60.0

    public var id: Double { rawValue }

    public var label: String {
        switch self {
        case .fps24: return "24 fps"
        case .fps2997: return "29.97 fps"
        case .fps30: return "30 fps"
        case .fps50: return "50 fps"
        case .fps5994: return "59.94 fps"
        case .fps60: return "60 fps"
        }
    }
}

/// Hardware codecs accelerated by the Apple Silicon Media Engine.
public enum VideoCodec: String, Codable, CaseIterable, Sendable, Identifiable {
    case h264 = "H.264 (Apple Media Engine)"
    case hevc = "HEVC / H.265 (10-bit Ready)"
    case proRes422 = "Apple ProRes 422"
    case proRes422HQ = "Apple ProRes 422 HQ"

    public var id: String { rawValue }
}

/// Configuration for RTMP live streaming destinations.
public struct StreamTarget: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID = UUID()
    public var name: String
    public var rtmpURL: String
    public var streamKey: String
    public var videoBitrateKbps: Int = 6000
    public var audioBitrateKbps: Int = 160
    public var keyframeIntervalSeconds: Int = 2
    public var isEnabled: Bool = true

    public init(
        id: UUID = UUID(),
        name: String,
        rtmpURL: String,
        streamKey: String = "",
        videoBitrateKbps: Int = 6000,
        audioBitrateKbps: Int = 160,
        keyframeIntervalSeconds: Int = 2,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.rtmpURL = rtmpURL
        self.streamKey = streamKey
        self.videoBitrateKbps = videoBitrateKbps
        self.audioBitrateKbps = audioBitrateKbps
        self.keyframeIntervalSeconds = keyframeIntervalSeconds
        self.isEnabled = isEnabled
    }

    public static let defaultYouTube = StreamTarget(
        name: "YouTube Live",
        rtmpURL: "rtmp://a.rtmp.youtube.com/live2",
        streamKey: "",
        videoBitrateKbps: 8000
    )

    public static let defaultTwitch = StreamTarget(
        name: "Twitch",
        rtmpURL: "rtmp://live.twitch.tv/app",
        streamKey: "",
        videoBitrateKbps: 6000
    )
}

/// Local recording configuration (AVAssetWriter + VideoToolbox).
public struct RecordingConfig: Codable, Equatable, Sendable {
    public var directoryPath: String
    public var filePrefix: String = "SiliconCut"
    public var codec: VideoCodec = .hevc
    public var bitrateMbps: Int = 20
    public var containerExtension: String {
        switch codec {
        case .proRes422, .proRes422HQ: return "mov"
        case .h264, .hevc: return "mp4"
        }
    }

    public init(
        directoryPath: String = "~/Movies/SiliconCut",
        filePrefix: String = "SiliconCut",
        codec: VideoCodec = .hevc,
        bitrateMbps: Int = 20
    ) {
        self.directoryPath = directoryPath
        self.filePrefix = filePrefix
        self.codec = codec
        self.bitrateMbps = bitrateMbps
    }
}

/// Real-time telemetry reported by the Metal compositor and encoders.
public struct OutputTelemetry: Codable, Equatable, Sendable {
    public var actualFPS: Double = 60.0
    public var gpuFrameTimeMs: Double = 2.4
    public var droppedFrames: Int = 0
    public var isRecording: Bool = false
    public var recordingDurationSeconds: Double = 0
    public var recordingFileSizeMB: Double = 0
    public var isStreaming: Bool = false
    public var streamingDurationSeconds: Double = 0
    public var streamBitrateKbps: Double = 0
    public var isExternalDisplayActive: Bool = false
    public var webControllerRunning: Bool = true
    public var webControllerPort: Int = 8088

    public init() {}
}
