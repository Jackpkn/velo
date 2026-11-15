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
public struct BackgroundStyle: Codable, Equatable, Sendable {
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
    /// Inset of the video on each side, as a fraction of the frame (0...0.25).
    public var padding = 0.08
    /// Corner radius as a fraction of the video's shorter side (0...0.1).
    public var cornerRadius = 0.025
    public var shadow = true

    public init() {}

    public var preset: Preset {
        Self.presets.first { $0.id == presetID } ?? Self.presets[0]
    }

    /// Whether this style changes the picture at all.
    public var isVisible: Bool { enabled && (padding > 0.001 || cornerRadius > 0.001) }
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

    public init() {}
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

    public var zoomEnabled = true
    public var zoom = ZoomSettings()
    /// Hand-edited segments. `nil` means "plan automatically from clicks".
    public var zoomSegments: [ZoomSegment]?

    public var background = BackgroundStyle()
    public var cursor = CursorStyle()
    public var captions = CaptionStyle()

    public init() {}

    /// Sensible defaults for a fresh recording.
    public init(log: InteractionLog?) {
        self.init()
        cursor.renderCursor = log?.systemCursorHidden ?? false
        zoomEnabled = !(log?.events.isEmpty ?? true)
    }

    public init(from decoder: Decoder) throws {
        let d = EditSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trimStart = try c.decodeIfPresent(Double.self, forKey: .trimStart)
        trimEnd = try c.decodeIfPresent(Double.self, forKey: .trimEnd)
        zoomEnabled = try c.decodeIfPresent(Bool.self, forKey: .zoomEnabled) ?? d.zoomEnabled
        zoom = try c.decodeIfPresent(ZoomSettings.self, forKey: .zoom) ?? d.zoom
        zoomSegments = try c.decodeIfPresent([ZoomSegment].self, forKey: .zoomSegments)
        background = try c.decodeIfPresent(BackgroundStyle.self, forKey: .background) ?? d.background
        cursor = try c.decodeIfPresent(CursorStyle.self, forKey: .cursor) ?? d.cursor
        captions = try c.decodeIfPresent(CaptionStyle.self, forKey: .captions) ?? d.captions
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
