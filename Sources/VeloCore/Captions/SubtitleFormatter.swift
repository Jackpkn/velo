import Foundation

/// Export formats for captions.
public enum SubtitleFormat: String, CaseIterable, Sendable {
    case srt
    case webVTT
    case plainText

    public var fileExtension: String {
        switch self {
        case .srt: "srt"
        case .webVTT: "vtt"
        case .plainText: "txt"
        }
    }

    public var displayName: String {
        switch self {
        case .srt: "SubRip (.srt)"
        case .webVTT: "WebVTT (.vtt)"
        case .plainText: "Plain Text (.txt)"
        }
    }
}

/// Serializes caption cues to subtitle files.
///
/// SRT is what video editors and YouTube expect; WebVTT is what browsers and
/// AVPlayer load natively. They differ in small but strict ways (header,
/// decimal separator, escaping), which is why they're generated here rather
/// than by string templates at call sites.
public enum SubtitleFormatter {
    public static func string(for cues: [CaptionCue], format: SubtitleFormat) -> String {
        switch format {
        case .srt: srt(cues)
        case .webVTT: webVTT(cues)
        case .plainText: plainText(cues)
        }
    }

    /// SubRip: numbered blocks, `HH:MM:SS,mmm` timestamps, blank line after each block.
    public static func srt(_ cues: [CaptionCue]) -> String {
        var output = ""
        var number = 1
        for cue in cues {
            let lines = cleanLines(cue.lines)
            guard !lines.isEmpty else { continue }
            output += "\(number)\n"
            output += "\(timestamp(cue.start, separator: ",")) --> \(timestamp(cue.end, separator: ","))\n"
            output += lines.joined(separator: "\n") + "\n\n"
            number += 1
        }
        return output
    }

    /// WebVTT: `WEBVTT` header, `HH:MM:SS.mmm` timestamps, HTML-escaped text.
    public static func webVTT(_ cues: [CaptionCue]) -> String {
        var output = "WEBVTT\n\n"
        for cue in cues {
            let lines = cleanLines(cue.lines).map(escapeVTT)
            guard !lines.isEmpty else { continue }
            output += "\(timestamp(cue.start, separator: ".")) --> \(timestamp(cue.end, separator: "."))\n"
            output += lines.joined(separator: "\n") + "\n\n"
        }
        return output
    }

    /// One cue per line, no timing: handy for pasting a transcript into notes.
    public static func plainText(_ cues: [CaptionCue]) -> String {
        let lines = cues.map { TokenJoiner.join(cleanLines($0.lines)) }.filter { !$0.isEmpty }
        return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }

    /// `HH:MM:SS<sep>mmm`, rounded to the nearest millisecond. Hours grow past
    /// two digits rather than wrapping, and negative/non-finite times clamp to zero.
    public static func timestamp(_ seconds: Double, separator: Character) -> String {
        let clamped = seconds.isFinite ? max(0, seconds) : 0
        let totalMilliseconds = Int((clamped * 1000).rounded())
        let milliseconds = totalMilliseconds % 1000
        let totalSeconds = totalMilliseconds / 1000
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds / 60) % 60
        let secs = totalSeconds % 60
        return pad(hours, 2) + ":" + pad(minutes, 2) + ":" + pad(secs, 2) + String(separator) + pad(milliseconds, 3)
    }

    // MARK: - Helpers

    private static func pad(_ value: Int, _ width: Int) -> String {
        let digits = String(value)
        return digits.count >= width ? digits : String(repeating: "0", count: width - digits.count) + digits
    }

    /// A blank line inside a cue would terminate the block in both formats, so
    /// empty lines are dropped and embedded newlines flattened.
    private static func cleanLines(_ lines: [String]) -> [String] {
        lines
            .map { $0.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// WebVTT cue text is parsed for tags and entities, and `-->` is forbidden.
    private static func escapeVTT(_ line: String) -> String {
        line
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
