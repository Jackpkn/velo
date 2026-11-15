import Foundation

/// What part of the screen a recording captures.
public enum CaptureMode: String, Codable, CaseIterable, Identifiable {
    case display
    case window
    case area

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .display: "Full Screen"
        case .window: "Window"
        case .area: "Area"
        }
    }
}

public enum VideoCodec: String, Codable, CaseIterable, Identifiable {
    case h264
    case hevc

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .h264: "H.264 (most compatible)"
        case .hevc: "HEVC (smaller files)"
        }
    }

    /// Target bits per pixel per frame. HEVC reaches the same quality at roughly 60% of the rate.
    var bitsPerPixel: Double {
        switch self {
        case .h264: 0.10
        case .hevc: 0.06
        }
    }
}

/// User-facing recording preferences. Persisted between launches.
public struct RecordingOptions: Codable, Equatable {
    public var mode: CaptureMode = .display
    public var displayID: UInt32?
    public var windowID: UInt32?

    public var cameraEnabled = true
    public var cameraID: String?

    public var microphoneEnabled = true
    public var microphoneID: String?

    public var systemAudioEnabled = true

    public var countdownSeconds = 3
    public var frameRate = 30
    public var codec: VideoCodec = .h264
    public var showsCursor = true

    public static let supportedFrameRates = [24, 30, 60]
    public static let supportedCountdowns = [0, 3, 5]

    public init() {}

    // Decoding is tolerant of missing keys so that adding a new preference
    // never wipes out a user's saved settings.
    public init(from decoder: Decoder) throws {
        let defaults = RecordingOptions()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(CaptureMode.self, forKey: .mode) ?? defaults.mode
        displayID = try c.decodeIfPresent(UInt32.self, forKey: .displayID)
        windowID = try c.decodeIfPresent(UInt32.self, forKey: .windowID)
        cameraEnabled = try c.decodeIfPresent(Bool.self, forKey: .cameraEnabled) ?? defaults.cameraEnabled
        cameraID = try c.decodeIfPresent(String.self, forKey: .cameraID)
        microphoneEnabled = try c.decodeIfPresent(Bool.self, forKey: .microphoneEnabled) ?? defaults.microphoneEnabled
        microphoneID = try c.decodeIfPresent(String.self, forKey: .microphoneID)
        systemAudioEnabled = try c.decodeIfPresent(Bool.self, forKey: .systemAudioEnabled) ?? defaults.systemAudioEnabled
        countdownSeconds = try c.decodeIfPresent(Int.self, forKey: .countdownSeconds) ?? defaults.countdownSeconds
        frameRate = try c.decodeIfPresent(Int.self, forKey: .frameRate) ?? defaults.frameRate
        codec = try c.decodeIfPresent(VideoCodec.self, forKey: .codec) ?? defaults.codec
        showsCursor = try c.decodeIfPresent(Bool.self, forKey: .showsCursor) ?? defaults.showsCursor
        sanitize()
    }

    /// Clamps values that may have been persisted by an older or newer build.
    public mutating func sanitize() {
        if !Self.supportedFrameRates.contains(frameRate) { frameRate = 30 }
        countdownSeconds = min(max(countdownSeconds, 0), 10)
    }
}

/// Encoder sizing rules shared by the live writer and the trim exporter.
public enum VideoEncodingProfile {
    public static let minimumBitRate = 2_000_000
    public static let maximumBitRate = 80_000_000

    public static func averageBitRate(width: Int, height: Int, frameRate: Int, codec: VideoCodec) -> Int {
        let raw = Double(width * height * frameRate) * codec.bitsPerPixel
        return min(max(Int(raw), minimumBitRate), maximumBitRate)
    }

    /// Hardware encoders require even dimensions.
    public static func evenPixels(_ value: Double) -> Int {
        let rounded = Int(value.rounded())
        return max(2, rounded - rounded % 2)
    }
}
