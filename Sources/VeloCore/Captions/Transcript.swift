import Foundation

/// One recognized word (or punctuation token) with its position in file time.
///
/// Times are seconds from the start of the video so a transcript lines up with
/// the same clock as `InteractionLog` and can be trimmed the same way.
public struct TranscriptWord: Codable, Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }

    public var duration: Double { max(0, end - start) }
}

/// Sidecar document holding the speech transcript of a recording
/// (`<name>.transcript.json`, next to the video).
///
/// Words are stored flat rather than pre-grouped into captions: cue layout is
/// a presentation decision (line length, export format) that `CaptionBuilder`
/// makes on demand, so the persisted data stays stable when those rules change.
public struct Transcript: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let sidecarSuffix = ".transcript.json"

    public var version: Int
    /// BCP-47 identifier of the language the audio was transcribed in, e.g. `en-US`.
    public var locale: String
    /// Duration of the transcribed media in seconds.
    public var duration: Double
    public var words: [TranscriptWord]

    public init(locale: String, duration: Double, words: [TranscriptWord]) {
        self.version = Self.currentVersion
        self.locale = locale
        self.duration = duration
        self.words = words
    }

    public var isEmpty: Bool { words.isEmpty }

    /// The transcript as readable prose, with punctuation tokens attached to
    /// their neighbours ("Hello , world" → "Hello, world").
    public var plainText: String {
        TokenJoiner.join(words.map(\.text))
    }

    /// Re-bases the transcript onto a trimmed clip spanning `start...end` of the original.
    ///
    /// A word is kept when its midpoint lies inside the range, so a cut through
    /// the middle of a word keeps it on the side where most of it is audible
    /// instead of duplicating or dropping it. Kept words are clamped to the clip.
    public func trimmed(start: Double, end: Double) -> Transcript {
        var copy = self
        copy.duration = max(0, end - start)
        guard end >= start else {
            copy.words = []
            return copy
        }
        copy.words = words
            .filter { word in
                let mid = (word.start + max(word.start, word.end)) / 2
                return mid >= start && mid <= end
            }
            .map { word in
                TranscriptWord(
                    text: word.text,
                    start: min(max(word.start, start), end) - start,
                    end: min(max(word.end, start), end) - start
                )
            }
        return copy
    }

    public static func sidecarURL(for videoURL: URL) -> URL {
        let base = videoURL.deletingPathExtension().lastPathComponent
        return videoURL.deletingLastPathComponent().appendingPathComponent(base + sidecarSuffix)
    }

    public func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public static func read(from url: URL) throws -> Transcript {
        try JSONDecoder().decode(Transcript.self, from: Data(contentsOf: url))
    }
}

/// Spacing rules for gluing recognizer tokens back into text.
///
/// Recognizers sometimes emit punctuation as separate tokens; naive
/// space-joining would produce "Hello , world" in captions.
enum TokenJoiner {
    /// Punctuation that hugs the token before it.
    static let closing: Set<Character> = [".", ",", "!", "?", ";", ":", "%", ")", "]", "}", "”", "’", "…", "»", "。", "，", "、", "！", "？"]
    /// Punctuation that hugs the token after it.
    static let opening: Set<Character> = ["(", "[", "{", "“", "‘", "¿", "¡", "«"]

    private static let punctuation = CharacterSet.punctuationCharacters.union(.symbols)

    static func isPunctuationOnly(_ token: String) -> Bool {
        !token.isEmpty && token.unicodeScalars.allSatisfy { punctuation.contains($0) }
    }

    static func attachesToPrevious(_ token: String) -> Bool {
        guard let first = token.first else { return false }
        return isPunctuationOnly(token) && closing.contains(first)
    }

    static func attachesToNext(_ token: String) -> Bool {
        guard let last = token.last else { return false }
        return isPunctuationOnly(token) && opening.contains(last)
    }

    static func join(_ tokens: [String]) -> String {
        var result = ""
        var previous: String?
        for raw in tokens {
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { continue }
            if let previous, !attachesToPrevious(token), !attachesToNext(previous) {
                result += " "
            }
            result += token
            previous = token
        }
        return result
    }
}
