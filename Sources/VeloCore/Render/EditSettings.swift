import CoreGraphics
import Foundation

/// An RGBA color that survives JSON round-trips (stored as "#RRGGBB" or "#RRGGBBAA").
public struct RGBAColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init?(hex: String) {
        var string = hex.trimmingCharacters(in: .whitespaces)
        if string.hasPrefix("#") { string.removeFirst() }
        guard string.count == 6 || string.count == 8, let value = UInt64(string, radix: 16) else { return nil }
        let hasAlpha = string.count == 8
        let shift: UInt64 = hasAlpha ? 8 : 0
        red = Double((value >> (16 + shift)) & 0xFF) / 255
        green = Double((value >> (8 + shift)) & 0xFF) / 255
        blue = Double((value >> shift) & 0xFF) / 255
        alpha = hasAlpha ? Double(value & 0xFF) / 255 : 1
    }

    public var hex: String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        let rgb = String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
        return alpha < 1 ? rgb + String(format: "%02X", byte(alpha)) : rgb
    }

    public init(from decoder: Decoder) throws {
        let string = try decoder.singleValueContainer().decode(String.self)
        guard let color = RGBAColor(hex: string) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid color \(string)"))
        }
        self = color
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hex)
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}

/// Backdrop that frames the recording (Screen Studio-style "wallpaper").
public struct BackdropStyle: Codable, Equatable, Sendable {
    public struct Preset: Identifiable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var colors: [RGBAColor] // 1 = solid, 2 = linear gradient
    }

    public static let presets: [Preset] = [
        Preset(id: "sunset", name: "Sunset", colors: [RGBAColor(hex: "#FF7E5F")!, RGBAColor(hex: "#6A3093")!]),
        Preset(id: "ocean", name: "Ocean", colors: [RGBAColor(hex: "#2193B0")!, RGBAColor(hex: "#1A2A6C")!]),
        Preset(id: "mint", name: "Mint", colors: [RGBAColor(hex: "#43E97B")!, RGBAColor(hex: "#1E7A8C")!]),
        Preset(id: "candy", name: "Candy", colors: [RGBAColor(hex: "#F857A6")!, RGBAColor(hex: "#5B47FB")!]),
        Preset(id: "midnight", name: "Midnight", colors: [RGBAColor(hex: "#232526")!, RGBAColor(hex: "#414345")!]),
        Preset(id: "snow", name: "Snow", colors: [RGBAColor(hex: "#F5F7FA")!, RGBAColor(hex: "#C3CFE2")!]),
        Preset(id: "black", name: "Black", colors: [RGBAColor(hex: "#000000")!]),
        Preset(id: "white", name: "White", colors: [RGBAColor(hex: "#FFFFFF")!]),
    ]

    public var enabled = false
    public var presetID = "sunset"
    /// Optional path to a user-chosen background image file; overrides `presetID` when set.
    public var customImagePath: String?
    /// Gaussian blur radius applied to custom background images (0 = sharp).
    public var customImageBlur: Double = 0
    /// Inset of the video on each side, as a fraction of the frame (0...0.25).
    public var padding = 0.08
    /// Corner radius as a fraction of the video's shorter side (0...0.1).
    public var cornerRadius = 0.025
    public var shadow = true
    /// Subtle 3D perspective tilt during zoomed regions (0 = flat, 1 = full).
    public var tilt3D: Double = 0

    public init() {}

    public init(from decoder: Decoder) throws {
        let d = BackdropStyle()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        presetID = try c.decodeIfPresent(String.self, forKey: .presetID) ?? d.presetID
        customImagePath = try c.decodeIfPresent(String.self, forKey: .customImagePath)
        customImageBlur = try c.decodeIfPresent(Double.self, forKey: .customImageBlur) ?? d.customImageBlur
        padding = try c.decodeIfPresent(Double.self, forKey: .padding) ?? d.padding
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? d.cornerRadius
        shadow = try c.decodeIfPresent(Bool.self, forKey: .shadow) ?? d.shadow
        tilt3D = try c.decodeIfPresent(Double.self, forKey: .tilt3D) ?? d.tilt3D
    }

    public var preset: Preset {
        Self.presets.first { $0.id == presetID } ?? Self.presets[0]
    }

    /// Whether this style changes the picture at all.
    public var isVisible: Bool { enabled && (padding > 0.001 || cornerRadius > 0.001 || tilt3D > 0.01) }
}

/// Non-destructive visual overlay placed in normalized video space (0...1, top-left origin).
public struct AnnotationOverlay: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case box
        case arrow
        case text
        case blur

        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .box: "Box"
            case .arrow: "Arrow"
            case .text: "Text"
            case .blur: "Blur"
            }
        }
        public var symbolName: String {
            switch self {
            case .box: "rectangle"
            case .arrow: "arrow.up.right"
            case .text: "textformat"
            case .blur: "eye.slash"
            }
        }
    }

    public var id: UUID
    public var kind: Kind
    /// Active window in source-video seconds.
    public var start: Double
    public var end: Double
    /// For `.box`/`.blur`: top-left x/y. For `.text`: badge center x/y. For `.arrow`: tail x/y.
    public var x: Double
    public var y: Double
    /// For `.box`/`.blur`: box width/height. For `.arrow`: tip (endX, endY). Unused for `.text`.
    public var width: Double
    public var height: Double
    public var text: String
    public var color: RGBAColor
    public var strokeScale: Double
    public var fontScale: Double

    public init(
        id: UUID = UUID(),
        kind: Kind,
        start: Double,
        end: Double,
        x: Double,
        y: Double,
        width: Double = 0.25,
        height: Double = 0.18,
        text: String = "Note",
        color: RGBAColor = RGBAColor(red: 1.0, green: 0.23, blue: 0.19),
        strokeScale: Double = 1.0,
        fontScale: Double = 0.036
    ) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.text = text
        self.color = color
        self.strokeScale = strokeScale
        self.fontScale = fontScale
    }

    public func isActive(at time: Double) -> Bool {
        time >= start && time <= end
    }
}

/// How the pointer is drawn in edited exports.
public struct CursorStyle: Codable, Equatable, Sendable {
    /// Draw a smoothed cursor from the recorded path. Only sensible when the
    /// system cursor was hidden during capture, otherwise there'd be two.
    public var renderCursor = false
    /// Multiplier on the natural cursor size (1 = normal, 2 = double).
    public var size = 1.5
    /// Gaussian smoothing in seconds (0 = raw).
    public var smoothing = 0.08
    /// Soft pulse at every click; works with either cursor mode.
    public var highlightClicks = true
    /// Subtle directional velocity trail during fast pointer sweeps.
    public var motionBlur = false
    /// Render active keystroke HUD pills over the exported video.
    public var showKeystrokes = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let d = CursorStyle()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        renderCursor = try c.decodeIfPresent(Bool.self, forKey: .renderCursor) ?? d.renderCursor
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? d.size
        smoothing = try c.decodeIfPresent(Double.self, forKey: .smoothing) ?? d.smoothing
        highlightClicks = try c.decodeIfPresent(Bool.self, forKey: .highlightClicks) ?? d.highlightClicks
        motionBlur = try c.decodeIfPresent(Bool.self, forKey: .motionBlur) ?? d.motionBlur
        showKeystrokes = try c.decodeIfPresent(Bool.self, forKey: .showKeystrokes) ?? d.showKeystrokes
    }
}

/// A removed range (`start...end` in source video seconds) omitted via ripple cut.
public struct CutRange: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var start: Double
    public var end: Double

    public init(id: UUID = UUID(), start: Double, end: Double) {
        self.id = id
        self.start = min(start, end)
        self.end = max(start, end)
    }

    public var duration: Double { max(0, end - start) }
}

/// Playback speed multiplier over a source time window.
public struct SpeedSegment: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var start: Double
    public var end: Double
    public var rate: Double

    public init(id: UUID = UUID(), start: Double, end: Double, rate: Double = 2.0) {
        self.id = id
        self.start = min(start, end)
        self.end = max(start, end)
        self.rate = max(0.25, min(rate, 8.0))
    }

    public var duration: Double { max(0, end - start) }
}

/// Output canvas aspect ratio presets (including vertical social video).
public enum AspectRatioPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case original
    case landscape16x9
    case vertical9x16
    case square1x1
    case portrait4x5

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .original: return "Original"
        case .landscape16x9: return "16:9"
        case .vertical9x16: return "9:16"
        case .square1x1: return "1:1"
        case .portrait4x5: return "4:5"
        }
    }

    public var aspectValue: Double? {
        switch self {
        case .original: return nil
        case .landscape16x9: return 16.0 / 9.0
        case .vertical9x16: return 9.0 / 16.0
        case .square1x1: return 1.0
        case .portrait4x5: return 4.0 / 5.0
        }
    }

    /// Computes an even-pixel canvas size matching this preset near the source resolution.
    public func outputSize(for sourceSize: CGSize) -> CGSize {
        guard let targetRatio = aspectValue, sourceSize.width > 0, sourceSize.height > 0 else {
            return sourceSize
        }
        let maxLongEdge = max(sourceSize.width, sourceSize.height)
        let width: Double
        let height: Double
        if targetRatio >= 1.0 {
            width = min(max(maxLongEdge, 1280), 3840)
            height = width / targetRatio
        } else {
            height = min(max(maxLongEdge, 1280), 3840)
            width = height * targetRatio
        }
        return CGSize(
            width: Double(VideoEncodingProfile.evenPixels(width)),
            height: Double(VideoEncodingProfile.evenPixels(height))
        )
    }
}

/// Post-production audio enhancement options.
public struct AudioStyle: Codable, Equatable, Sendable {
    public var voiceIsolation = false
    public var loudnessNormalize = false
    public var autoDuckSystemAudio = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let d = AudioStyle()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        voiceIsolation = try c.decodeIfPresent(Bool.self, forKey: .voiceIsolation) ?? d.voiceIsolation
        loudnessNormalize = try c.decodeIfPresent(Bool.self, forKey: .loudnessNormalize) ?? d.loudnessNormalize
        autoDuckSystemAudio = try c.decodeIfPresent(Bool.self, forKey: .autoDuckSystemAudio) ?? d.autoDuckSystemAudio
    }

    public var isActive: Bool { voiceIsolation || loudnessNormalize || autoDuckSystemAudio }
}

/// Compositing layout when a separate `<name>.cam.mp4` track exists.
public struct CameraLayerStyle: Codable, Equatable, Sendable {
    public enum Layout: String, CaseIterable, Codable, Identifiable, Sendable {
        case cornerBubble
        case splitRight
        case hidden

        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .cornerBubble: return "Corner Bubble"
            case .splitRight: return "Split Screen"
            case .hidden: return "Hidden"
            }
        }
    }

    public var layout: Layout = .cornerBubble
    /// Normalized anchor in frame coordinates when `layout == .cornerBubble`.
    public var normalizedX: Double = 0.86
    public var normalizedY: Double = 0.80
    /// Diameter fraction relative to shorter output dimension (0.12...0.40).
    public var sizeFraction: Double = 0.22
    public var roundness: Double = 1.0

    public init() {}

    public init(from decoder: Decoder) throws {
        let d = CameraLayerStyle()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        layout = (try? c.decodeIfPresent(Layout.self, forKey: .layout)) ?? d.layout
        normalizedX = try c.decodeIfPresent(Double.self, forKey: .normalizedX) ?? d.normalizedX
        normalizedY = try c.decodeIfPresent(Double.self, forKey: .normalizedY) ?? d.normalizedY
        sizeFraction = try c.decodeIfPresent(Double.self, forKey: .sizeFraction) ?? d.sizeFraction
        roundness = try c.decodeIfPresent(Double.self, forKey: .roundness) ?? d.roundness
    }
}

/// Burned-in captions.
public struct CaptionStyle: Codable, Equatable, Sendable {
    public var burnIn = false
    /// Font size as a fraction of video height.
    public var fontScale = 0.045

    public init() {}
}

/// Every edit applied to a recording. Stored as `<name>.edit.json` next to the
/// video so edits are non-destructive and survive relaunches.
public struct EditSettings: Codable, Equatable, Sendable {
    public var trimStart: Double?
    public var trimEnd: Double?
    public var cutRanges: [CutRange] = []
    public var speedSegments: [SpeedSegment] = []
    public var globalSpeed: Double = 1.0

    public var aspectRatio: AspectRatioPreset = .original

    public var zoomEnabled = true
    public var zoom = ZoomSettings()
    /// Hand-edited segments. `nil` means "plan automatically from clicks".
    public var zoomSegments: [ZoomSegment]?

    public var background = BackdropStyle()
    public var cursor = CursorStyle()
    public var captions = CaptionStyle()
    public var audio = AudioStyle()
    public var cameraLayer = CameraLayerStyle()
    public var annotations: [AnnotationOverlay] = []
    public var chapters: [ChapterMarker]?

    public init() {}

    /// Sensible defaults for a fresh recording.
    public init(log: InteractionLog?) {
        self.init()
        cursor.renderCursor = log?.systemCursorHidden ?? false
        cursor.showKeystrokes = !(log?.keystrokes.isEmpty ?? true)
        zoomEnabled = !(log?.events.isEmpty ?? true)
        if let chapters = log?.chapters, !chapters.isEmpty {
            self.chapters = chapters
        }
    }

    public init(from decoder: Decoder) throws {
        let d = EditSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trimStart = try c.decodeIfPresent(Double.self, forKey: .trimStart)
        trimEnd = try c.decodeIfPresent(Double.self, forKey: .trimEnd)
        cutRanges = try c.decodeIfPresent([CutRange].self, forKey: .cutRanges) ?? d.cutRanges
        speedSegments = try c.decodeIfPresent([SpeedSegment].self, forKey: .speedSegments) ?? d.speedSegments
        globalSpeed = try c.decodeIfPresent(Double.self, forKey: .globalSpeed) ?? d.globalSpeed
        aspectRatio = (try? c.decodeIfPresent(AspectRatioPreset.self, forKey: .aspectRatio)) ?? d.aspectRatio
        zoomEnabled = try c.decodeIfPresent(Bool.self, forKey: .zoomEnabled) ?? d.zoomEnabled
        zoom = try c.decodeIfPresent(ZoomSettings.self, forKey: .zoom) ?? d.zoom
        zoomSegments = try c.decodeIfPresent([ZoomSegment].self, forKey: .zoomSegments)
        background = try c.decodeIfPresent(BackdropStyle.self, forKey: .background) ?? d.background
        cursor = try c.decodeIfPresent(CursorStyle.self, forKey: .cursor) ?? d.cursor
        captions = try c.decodeIfPresent(CaptionStyle.self, forKey: .captions) ?? d.captions
        audio = try c.decodeIfPresent(AudioStyle.self, forKey: .audio) ?? d.audio
        cameraLayer = try c.decodeIfPresent(CameraLayerStyle.self, forKey: .cameraLayer) ?? d.cameraLayer
        annotations = try c.decodeIfPresent([AnnotationOverlay].self, forKey: .annotations) ?? d.annotations
        chapters = try c.decodeIfPresent([ChapterMarker].self, forKey: .chapters)
    }

    public static func sidecarURL(for videoURL: URL) -> URL {
        let base = videoURL.deletingPathExtension().lastPathComponent
        return videoURL.deletingLastPathComponent().appendingPathComponent(base + ".edit.json")
    }

    public func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public static func read(from url: URL) throws -> EditSettings {
        try JSONDecoder().decode(EditSettings.self, from: Data(contentsOf: url))
    }
}
