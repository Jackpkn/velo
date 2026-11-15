import Foundation

/// A single on-screen caption: up to a few short lines shown for `start..<end`.
public struct CaptionCue: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var lines: [String]

    public init(start: Double, end: Double, lines: [String]) {
        self.start = start
        self.end = end
        self.lines = lines
    }

    /// The cue's lines as one sentence fragment, e.g. for search or accessibility.
    public var text: String { lines.joined(separator: " ") }
    public var duration: Double { max(0, end - start) }
}

/// Groups transcript words into readable caption cues.
///
/// The defaults follow common broadcast/streaming subtitle guidelines:
/// ≤ 42 characters per line, ≤ 2 lines, ≤ 6 s on screen, so a cue can be read
/// at normal speed without covering much of the video. Cues end at sentence
/// boundaries and at pauses so captions follow the speaker's phrasing, and
/// clear the screen during silence. When a cue overflows mid-sentence, it is
/// split after the last comma/semicolon if one is reasonably placed.
///
/// Pure value logic: no I/O, deterministic, fully unit tested.
public struct CaptionBuilder: Sendable {
    public struct Configuration: Equatable, Sendable {
        public var maxCharactersPerLine: Int
        public var maxLines: Int
        /// Longest time a cue may cover, in seconds. A single word longer than this still gets one cue.
        public var maxCueDuration: Double
        /// Silence (seconds) between words that always starts a new cue.
        public var pauseThreshold: Double
        /// Short cues are extended to this duration when the next cue leaves room,
        /// because a flash shorter than ~0.8 s can't be read.
        public var minCueDuration: Double

        public init(
            maxCharactersPerLine: Int = 42,
            maxLines: Int = 2,
            maxCueDuration: Double = 6,
            pauseThreshold: Double = 0.6,
            minCueDuration: Double = 0.8
        ) {
            self.maxCharactersPerLine = max(1, maxCharactersPerLine)
            self.maxLines = max(1, maxLines)
            self.maxCueDuration = max(0, maxCueDuration)
            self.pauseThreshold = max(0, pauseThreshold)
            self.minCueDuration = max(0, minCueDuration)
        }
    }

    public var configuration: Configuration

    public init(configuration: Configuration = .init()) {
        self.configuration = configuration
    }

    public func cues(for transcript: Transcript) -> [CaptionCue] {
        cues(for: transcript.words)
    }

    public func cues(for words: [TranscriptWord]) -> [CaptionCue] {
        let groups = group(units(from: words))
        let cues = groups.map { group in
            CaptionCue(
                start: group[0].start,
                end: group.map(\.end).max() ?? group[0].end,
                lines: layout(group.map(\.text)) ?? forcedLayout(group.map(\.text))
            )
        }
        return fixTiming(cues)
    }

    // MARK: - Units

    /// A word with any punctuation tokens glued on. Lines never break inside a unit.
    struct Unit: Equatable {
        var text: String
        var start: Double
        var end: Double
    }

    func units(from words: [TranscriptWord]) -> [Unit] {
        var units: [Unit] = []
        var pendingOpening: Unit?

        for word in words {
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let start = word.start.isFinite ? max(0, word.start) : (units.last?.end ?? 0)
            let end = word.end.isFinite ? max(start, word.end) : start

            if TokenJoiner.attachesToNext(text) {
                if var pending = pendingOpening {
                    pending.text += text
                    pending.end = max(pending.end, end)
                    pendingOpening = pending
                } else {
                    pendingOpening = Unit(text: text, start: start, end: end)
                }
            } else if TokenJoiner.attachesToPrevious(text), pendingOpening == nil, !units.isEmpty {
                units[units.count - 1].text += text
                units[units.count - 1].end = max(units[units.count - 1].end, end)
            } else if let pending = pendingOpening {
                units.append(Unit(text: pending.text + text, start: min(pending.start, start), end: max(pending.end, end)))
                pendingOpening = nil
            } else {
                units.append(Unit(text: text, start: start, end: end))
            }
        }
        if let pending = pendingOpening { units.append(pending) }
        return units
    }

    // MARK: - Grouping

    func group(_ units: [Unit]) -> [[Unit]] {
        var groups: [[Unit]] = []
        var current: [Unit] = []

        for unit in units {
            if let last = current.last {
                if Self.endsSentence(last.text) || unit.start - last.end > configuration.pauseThreshold {
                    groups.append(current)
                    current = []
                } else if !fits(current + [unit]) {
                    if let split = clauseSplitIndex(in: current), fits(Array(current[(split + 1)...]) + [unit]) {
                        groups.append(Array(current[...split]))
                        current = Array(current[(split + 1)...])
                    } else {
                        groups.append(current)
                        current = []
                    }
                }
            }
            current.append(unit)
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    private func fits(_ group: [Unit]) -> Bool {
        guard let first = group.first, let last = group.last else { return true }
        return last.end - first.start <= configuration.maxCueDuration && layout(group.map(\.text)) != nil
    }

    /// Last clause boundary (comma, semicolon…) that leaves a reasonably full
    /// first cue, so we don't strand a two-word cue just to honour a comma.
    private func clauseSplitIndex(in group: [Unit]) -> Int? {
        guard group.count >= 2 else { return nil }
        let minimumLength = configuration.maxCharactersPerLine / 2
        for index in stride(from: group.count - 2, through: 0, by: -1) where Self.endsClause(group[index].text) {
            let length = group[...index].map(\.text.count).reduce(0, +) + index
            if length >= minimumLength { return index }
        }
        return nil
    }

    // MARK: - Line layout

    /// Lays `texts` out within the line limits, or returns nil if they don't fit.
    ///
    /// Two-line cues are balanced (similar lengths read faster than one long
    /// line and a stub), preferring to break after punctuation.
    func layout(_ texts: [String]) -> [String]? {
        let limit = configuration.maxCharactersPerLine
        let tokens = texts.flatMap { chunk($0, limit: limit) }
        guard !tokens.isEmpty else { return [] }

        let single = tokens.joined(separator: " ")
        if single.count <= limit { return [single] }
        guard configuration.maxLines >= 2 else { return nil }

        if let lines = balancedTwoLines(tokens, limit: limit) { return lines }
        let lines = greedyWrap(tokens, limit: limit)
        return lines.count <= configuration.maxLines ? lines : nil
    }

    /// Used only when a single unit can't fit (e.g. a 100-character URL): wraps
    /// without a line-count limit rather than dropping text.
    private func forcedLayout(_ texts: [String]) -> [String] {
        let limit = configuration.maxCharactersPerLine
        return greedyWrap(texts.flatMap { chunk($0, limit: limit) }, limit: limit)
    }

    private func balancedTwoLines(_ tokens: [String], limit: Int) -> [String]? {
        guard tokens.count >= 2 else { return nil }
        let lengths = tokens.map(\.count)
        let total = lengths.reduce(0, +) + tokens.count - 1
        var best: (cost: Int, index: Int)?
        var firstLength = -1
        for index in 1..<tokens.count {
            firstLength += lengths[index - 1] + 1
            let secondLength = total - firstLength - 1
            guard firstLength <= limit, secondLength <= limit else { continue }
            let afterPunctuation = Self.endsClause(tokens[index - 1]) || Self.endsSentence(tokens[index - 1])
            // Balance first; a punctuation break is worth a few characters of imbalance.
            // Ties go to the bottom-heavy split, the conventional subtitle shape.
            var cost = abs(firstLength - secondLength) * 2 - (afterPunctuation ? 16 : 0)
            if firstLength > secondLength { cost += 1 }
            if best == nil || cost < best!.cost { best = (cost, index) }
        }
        guard let best else { return nil }
        return [
            tokens[..<best.index].joined(separator: " "),
            tokens[best.index...].joined(separator: " "),
        ]
    }

    private func greedyWrap(_ tokens: [String], limit: Int) -> [String] {
        var lines: [String] = []
        var line = ""
        for token in tokens {
            if line.isEmpty {
                line = token
            } else if line.count + 1 + token.count <= limit {
                line += " " + token
            } else {
                lines.append(line)
                line = token
            }
        }
        if !line.isEmpty { lines.append(line) }
        return lines
    }

    /// Hard-splits tokens longer than a line, which is the only way to honour
    /// the line limit for URLs and similar unbreakable strings.
    private func chunk(_ token: String, limit: Int) -> [String] {
        guard token.count > limit else { return [token] }
        var chunks: [String] = []
        var rest = Substring(token)
        while !rest.isEmpty {
            chunks.append(String(rest.prefix(limit)))
            rest = rest.dropFirst(limit)
        }
        return chunks
    }

    // MARK: - Timing

    /// Guarantees non-overlapping, non-empty cues and extends short ones.
    ///
    /// Recognizers can report overlapping or zero-length words; overlap would
    /// make players stack two captions, and zero-length cues are invisible.
    func fixTiming(_ input: [CaptionCue]) -> [CaptionCue] {
        var cues = input
        let minimum = configuration.minCueDuration
        for i in cues.indices {
            let previousEnd = i > 0 ? cues[i - 1].end : 0
            cues[i].start = max(cues[i].start, previousEnd)
            cues[i].end = max(cues[i].end, cues[i].start)

            if cues[i].duration < minimum {
                let nextStart = i + 1 < cues.count ? max(cues[i + 1].start, cues[i].start) : .infinity
                // Prefer extending into the following silence, then the preceding one.
                cues[i].end = max(cues[i].end, min(cues[i].start + minimum, nextStart))
                if cues[i].duration < minimum {
                    cues[i].start = max(previousEnd, min(cues[i].start, cues[i].end - minimum))
                }
            }
            // Degenerate timing (all words at one instant): give the cue a
            // readable duration anyway; the next cue gets pushed back above.
            if cues[i].duration == 0 {
                cues[i].end = cues[i].start + max(minimum, 0.001)
            }
        }
        return cues
    }

    // MARK: - Punctuation

    private static let trailingClosers: Set<Character> = ["\"", "'", ")", "]", "}", "”", "’", "»"]
    private static let sentenceEnders: Set<Character> = [".", "!", "?", "…", "。", "！", "？"]
    private static let clauseEnders: Set<Character> = [",", ";", ":", "—", "–", "，", "、", "；", "："]

    private static func lastSignificantCharacter(_ text: String) -> Character? {
        text.last(where: { !trailingClosers.contains($0) })
    }

    static func endsSentence(_ text: String) -> Bool {
        lastSignificantCharacter(text).map(sentenceEnders.contains) ?? false
    }

    static func endsClause(_ text: String) -> Bool {
        lastSignificantCharacter(text).map(clauseEnders.contains) ?? false
    }
}
