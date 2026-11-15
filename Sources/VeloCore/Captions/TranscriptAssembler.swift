import Foundation

/// A piece of recognized text with the audio time range it was heard in, as
/// delivered by a speech engine (an attributed-string run, a phrase, …).
struct TimedFragment: Equatable {
    var text: String
    var start: Double?
    var end: Double?

    init(text: String, start: Double? = nil, end: Double? = nil) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// Turns engine output into whitespace-delimited words with timing.
///
/// Engines don't agree on granularity: SpeechTranscriber attaches time ranges
/// to attributed-string runs that may hold a word, part of a word, trailing
/// punctuation or several words; whitespace runs carry no time at all. Working
/// per character makes all of those cases one algorithm: each non-space
/// character gets an equal share of its fragment's time range, and a word spans
/// the union of its characters. Words with no timed characters inherit the
/// previous word's end so the sequence stays monotonic.
enum TranscriptAssembler {
    static func words(from fragments: [TimedFragment]) -> [TranscriptWord] {
        var tokens: [(text: String, start: Double?, end: Double?)] = []
        var text = ""
        var start: Double?
        var end: Double?

        func finishToken() {
            if !text.isEmpty { tokens.append((text, start, end)) }
            text = ""
            start = nil
            end = nil
        }

        for fragment in fragments {
            let timing = validRange(fragment.start, fragment.end)
            let visibleCount = fragment.text.reduce(0) { $0 + ($1.isWhitespace ? 0 : 1) }
            var index = 0
            for character in fragment.text {
                if character.isWhitespace {
                    finishToken()
                    continue
                }
                text.append(character)
                if let timing, visibleCount > 0 {
                    let share = (timing.end - timing.start) / Double(visibleCount)
                    let charStart = timing.start + share * Double(index)
                    let charEnd = timing.start + share * Double(index + 1)
                    start = min(start ?? charStart, charStart)
                    end = max(end ?? charEnd, charEnd)
                }
                index += 1
            }
        }
        finishToken()

        // Fill in untimed tokens from their neighbours.
        var words: [TranscriptWord] = []
        words.reserveCapacity(tokens.count)
        for (i, token) in tokens.enumerated() {
            if let s = token.start, let e = token.end {
                words.append(TranscriptWord(text: token.text, start: s, end: e))
            } else {
                let anchor = words.last?.end
                    ?? tokens[(i + 1)...].first(where: { $0.start != nil })?.start
                    ?? 0
                words.append(TranscriptWord(text: token.text, start: anchor, end: anchor))
            }
        }
        return words
    }

    private static func validRange(_ start: Double?, _ end: Double?) -> (start: Double, end: Double)? {
        guard let start, let end, start.isFinite, end.isFinite else { return nil }
        let s = max(0, start)
        return (s, max(s, end))
    }
}
