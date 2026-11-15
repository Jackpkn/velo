import Foundation

/// What part of the screen a recording captures.
public enum CaptureMode: String, Codable, CaseIterable, Identifiable {
    case display
    case window
    case area
    /// Just the webcam, full frame (no screen).
    case camera
    /// Microphone and/or system audio only, saved as .m4a.
    case audio

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .display: "Full Screen"
        case .window: "Window"
        case .area: "Area"
        case .camera: "Camera"
        case .audio: "Audio"
        }
    }

    public var symbolName: String {
        switch self {
        case .display: "display"
        case .window: "macwindow"
        case .area: "rectangle.dashed"
        case .camera: "person.crop.square"
        case .audio: "waveform"
        }
    }

    /// Modes that capture the screen (and so support hiding apps, the camera bubble and click tracking).
    public var capturesScreen: Bool {
        switch self {
        case .display, .window, .area: true
        case .camera, .audio: false
        }
    }

    /// Modes where specific apps can be hidden from the capture.
    public var supportsHidingApps: Bool { self == .display || self == .area }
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
    public var autoFrameCamera = true

    public var microphoneEnabled = true
    public var microphoneID: String?

    public var systemAudioEnabled = true

    /// Hide while recording (full screen / area only).
    public var hideDesktopIcons = false
    public var hideNotifications = true
    public var hiddenAppBundleIDs: [String] = []

    public var countdownSeconds = 3
    public var frameRate = 30
    public var codec: VideoCodec = .h264
    public var showsCursor = true

    // Advanced recording & workflow options
    public var showKeystrokes = false
    public var captureUIElements = true
    public var separateCameraTrack = false
    public var cameraBackgroundBlur = false
    public var teleprompterEnabled = false
    public var teleprompterText = ""
    public var teleprompterWPM = 135

    public static let supportedFrameRates = [24, 30, 60]
    public static let supportedCountdowns = [0, 3, 5]

    public init() {}

    // Decoding is tolerant of missing keys so that adding a new preference
    // never wipes out a user's saved settings.
    public init(from decoder: Decoder) throws {
        let defaults = RecordingOptions()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // An unknown mode (from a newer build) falls back to the default instead of failing.
        mode = (try? c.decodeIfPresent(CaptureMode.self, forKey: .mode)) ?? defaults.mode
        displayID = try c.decodeIfPresent(UInt32.self, forKey: .displayID)
        windowID = try c.decodeIfPresent(UInt32.self, forKey: .windowID)
        cameraEnabled = try c.decodeIfPresent(Bool.self, forKey: .cameraEnabled) ?? defaults.cameraEnabled
        cameraID = try c.decodeIfPresent(String.self, forKey: .cameraID)
        autoFrameCamera = try c.decodeIfPresent(Bool.self, forKey: .autoFrameCamera) ?? defaults.autoFrameCamera
        microphoneEnabled = try c.decodeIfPresent(Bool.self, forKey: .microphoneEnabled) ?? defaults.microphoneEnabled
        microphoneID = try c.decodeIfPresent(String.self, forKey: .microphoneID)
        systemAudioEnabled = try c.decodeIfPresent(Bool.self, forKey: .systemAudioEnabled) ?? defaults.systemAudioEnabled
        hideDesktopIcons = try c.decodeIfPresent(Bool.self, forKey: .hideDesktopIcons) ?? defaults.hideDesktopIcons
        hideNotifications = try c.decodeIfPresent(Bool.self, forKey: .hideNotifications) ?? defaults.hideNotifications
        hiddenAppBundleIDs = try c.decodeIfPresent([String].self, forKey: .hiddenAppBundleIDs) ?? defaults.hiddenAppBundleIDs
        countdownSeconds = try c.decodeIfPresent(Int.self, forKey: .countdownSeconds) ?? defaults.countdownSeconds
        frameRate = try c.decodeIfPresent(Int.self, forKey: .frameRate) ?? defaults.frameRate
        codec = try c.decodeIfPresent(VideoCodec.self, forKey: .codec) ?? defaults.codec
        showsCursor = try c.decodeIfPresent(Bool.self, forKey: .showsCursor) ?? defaults.showsCursor
        showKeystrokes = try c.decodeIfPresent(Bool.self, forKey: .showKeystrokes) ?? defaults.showKeystrokes
        captureUIElements = try c.decodeIfPresent(Bool.self, forKey: .captureUIElements) ?? defaults.captureUIElements
        separateCameraTrack = try c.decodeIfPresent(Bool.self, forKey: .separateCameraTrack) ?? defaults.separateCameraTrack
        cameraBackgroundBlur = try c.decodeIfPresent(Bool.self, forKey: .cameraBackgroundBlur) ?? defaults.cameraBackgroundBlur
        teleprompterEnabled = try c.decodeIfPresent(Bool.self, forKey: .teleprompterEnabled) ?? defaults.teleprompterEnabled
        teleprompterText = try c.decodeIfPresent(String.self, forKey: .teleprompterText) ?? defaults.teleprompterText
        teleprompterWPM = try c.decodeIfPresent(Int.self, forKey: .teleprompterWPM) ?? defaults.teleprompterWPM
        sanitize()
    }

    /// Clamps values that may have been persisted by an older or newer build.
    public mutating func sanitize() {
        if !Self.supportedFrameRates.contains(frameRate) { frameRate = 30 }
        countdownSeconds = min(max(countdownSeconds, 0), 10)
        teleprompterWPM = min(max(teleprompterWPM, 60), 260)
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
