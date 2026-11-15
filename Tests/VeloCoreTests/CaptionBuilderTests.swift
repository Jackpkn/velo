import Foundation
import Testing
@testable import VeloCore

@Suite("CaptionBuilder")
struct CaptionBuilderTests {
    /// Evenly paced speech: one word every `step` seconds, each lasting `length`.
    private func words(_ text: String, from start: Double = 0, step: Double = 0.4, length: Double = 0.3) -> [TranscriptWord] {
        text.split(separator: " ").enumerated().map { index, word in
            let s = start + Double(index) * step
            return TranscriptWord(text: String(word), start: s, end: s + length)
        }
    }

    private let builder = CaptionBuilder()

    /// Invariants every output must satisfy, regardless of input.
    private func checkInvariants(_ cues: [CaptionCue], config: CaptionBuilder.Configuration = .init()) {
        for (index, cue) in cues.enumerated() {
            #expect(cue.end > cue.start, "cue \(index) has no duration")
            #expect(!cue.lines.isEmpty)
            for line in cue.lines {
                #expect(line.count <= config.maxCharactersPerLine, "line too long: \(line)")
                #expect(!line.isEmpty)
            }
            if index > 0 {
                #expect(cues[index - 1].end <= cue.start, "cues \(index - 1) and \(index) overlap")
            }
        }
    }

    @Test func emptyInputProducesNoCues() {
        #expect(builder.cues(for: []).isEmpty)
        #expect(builder.cues(for: Transcript(locale: "en-US", duration: 0, words: [])).isEmpty)
        #expect(builder.cues(for: [TranscriptWord(text: "  ", start: 0, end: 1)]).isEmpty)
    }

    @Test func singleWordIsExtendedToMinimumDuration() throws {
        let cues = builder.cues(for: [TranscriptWord(text: "Hi", start: 1, end: 1.2)])
        let cue = try #require(cues.first)
        #expect(cues.count == 1)
        #expect(cue.lines == ["Hi"])
        #expect(cue.start == 1)
        #expect(abs(cue.end - 1.8) < 1e-9)
    }

    @Test func longSpeechRespectsAllLimitsAndKeepsEveryWord() {
        let text = """
        so today I want to walk you through the new onboarding flow that we have been building for the last \
        couple of weeks and show you how the settings page connects to the billing dashboard without any reloads
        """
        let input = words(text, step: 0.3, length: 0.25)
        let cues = builder.cues(for: input)
        checkInvariants(cues)
        for cue in cues {
            #expect(cue.lines.count <= 2)
            #expect(cue.duration <= 6 + 1e-9)
        }
        #expect(cues.map(\.text).joined(separator: " ") == input.map(\.text).joined(separator: " "))
        #expect(cues.count > 2)
    }

    @Test func breaksAtSentenceEnds() {
        let cues = builder.cues(for: words("Hi there. How are you? Fine"))
        #expect(cues.map(\.text) == ["Hi there.", "How are you?", "Fine"])
        checkInvariants(cues)
    }

    @Test func sentenceEndInsideQuotesStillBreaks() {
        let cues = builder.cues(for: words("He said “stop.” Then left"))
        #expect(cues.map(\.text) == ["He said “stop.”", "Then left"])
    }

    @Test func breaksAtLongPausesOnly() {
        let first = words("one two")
        let afterShortPause = words("three", from: first.last!.end + 0.5)
        let afterLongPause = words("four", from: afterShortPause.last!.end + 0.7)
        let cues = builder.cues(for: first + afterShortPause + afterLongPause)
        #expect(cues.map(\.text) == ["one two three", "four"])
    }

    @Test func capsCueDuration() {
        // Slow speech: 12 short words over 12 s, all fitting on two lines by length.
        let input = words("a b c d e f g h i j k l", step: 1, length: 0.5)
        let cues = builder.cues(for: input)
        checkInvariants(cues)
        #expect(cues.count >= 2)
        for cue in cues {
            #expect(cue.duration <= 6 + 1e-9)
        }
    }

    @Test func singleWordLongerThanMaxDurationKeepsItsTiming() throws {
        let cues = builder.cues(for: [TranscriptWord(text: "Ummmm", start: 0, end: 9)])
        let cue = try #require(cues.first)
        #expect(cue.start == 0 && cue.end == 9)
    }

    @Test func prefersBreakingAtCommaWhenOverflowing() {
        let text = "When you open the dashboard for the first time, you will see a short guided tour of every panel"
        let cues = builder.cues(for: words(text, step: 0.25, length: 0.2))
        checkInvariants(cues)
        #expect(cues.first?.text == "When you open the dashboard for the first time,")
    }

    @Test func balancesTwoLines() throws {
        let cue = try #require(builder.cues(for: words("this sentence is long enough to need a second line of text")).first)
        try #require(cue.lines.count == 2)
        #expect(abs(cue.lines[0].count - cue.lines[1].count) <= 8)
        #expect(cue.lines[0].count <= cue.lines[1].count + 1)
    }

    @Test func prefersLineBreakAfterComma() throws {
        // A perfectly balanced split exists ("…pass, we" / "can ship…"), but the
        // comma break is close enough in length to win.
        let cue = try #require(builder.cues(for: words("Once the tests pass, we can ship the new build")).first)
        #expect(cue.lines == ["Once the tests pass,", "we can ship the new build"])
    }

    @Test func attachesPunctuationOnlyTokens() throws {
        let input = [
            TranscriptWord(text: "Hello", start: 0, end: 0.3),
            TranscriptWord(text: ",", start: 0.3, end: 0.3),
            TranscriptWord(text: "“", start: 0.4, end: 0.4),
            TranscriptWord(text: "world", start: 0.4, end: 0.7),
            TranscriptWord(text: "”", start: 0.7, end: 0.7),
            TranscriptWord(text: "!", start: 0.7, end: 0.7),
        ]
        let cues = builder.cues(for: input)
        #expect(cues.map(\.lines) == [["Hello, “world”!"]])
    }

    @Test func leadingPunctuationTokenDoesNotCrash() {
        let cues = builder.cues(for: [
            TranscriptWord(text: ",", start: 0, end: 0.1),
            TranscriptWord(text: "(", start: 0.1, end: 0.1),
        ])
        #expect(cues.map(\.text) == [", ("])
        checkInvariants(cues)
    }

    @Test func veryLongWordIsHardWrapped() throws {
        let url = "https://example.com/" + String(repeating: "x", count: 80)
        let cues = builder.cues(for: [TranscriptWord(text: url, start: 0, end: 2)])
        let cue = try #require(cues.first)
        #expect(cue.lines.allSatisfy { $0.count <= 42 })
        #expect(cue.lines.joined() == url)
    }

    @Test func overlappingWordTimesNeverProduceOverlappingCues() {
        let input = [
            TranscriptWord(text: "First.", start: 0, end: 2),
            TranscriptWord(text: "Second.", start: 1.5, end: 3),
            TranscriptWord(text: "Third.", start: 2.9, end: 3.1),
        ]
        let cues = builder.cues(for: input)
        #expect(cues.count == 3)
        checkInvariants(cues)
    }

    @Test func minimumDurationNeverOverlapsNextCue() throws {
        let cues = builder.cues(for: [
            TranscriptWord(text: "Yes.", start: 0, end: 0.2),
            TranscriptWord(text: "No.", start: 0.3, end: 0.5),
        ])
        try #require(cues.count == 2)
        #expect(cues[0].start == 0 && cues[0].end == 0.3)
        #expect(cues[1].start == 0.3 && abs(cues[1].end - 1.1) < 1e-9)
    }

    @Test func minimumDurationExtendsBackwardsIntoSilence() throws {
        let cues = builder.cues(for: [
            TranscriptWord(text: "Before.", start: 0, end: 0.5),
            TranscriptWord(text: "Short.", start: 3, end: 3.2),
            TranscriptWord(text: "Next.", start: 3.3, end: 4.5),
        ])
        try #require(cues.count == 3)
        #expect(cues[1].end == 3.3)
        #expect(abs(cues[1].start - 2.5) < 1e-9)
        checkInvariants(cues)
    }

    @Test func zeroDurationWordsStillGetVisibleCues() {
        let input = (0..<5).map { TranscriptWord(text: "word\($0).", start: 2, end: 2) }
        let cues = builder.cues(for: input)
        #expect(cues.count == 5)
        checkInvariants(cues)
        // Each gets a readable duration, the first by borrowing the silence before it.
        #expect(cues.allSatisfy { $0.duration >= 0.8 - 1e-9 })
        #expect(cues.first?.end == 2)
    }

    @Test func nonFiniteTimesAreSanitized() {
        let cues = builder.cues(for: [
            TranscriptWord(text: "ok", start: 0, end: 0.5),
            TranscriptWord(text: "weird", start: .nan, end: .infinity),
        ])
        checkInvariants(cues)
        #expect(cues.allSatisfy { $0.start.isFinite && $0.end.isFinite })
    }

    @Test func customConfigurationIsHonoured() {
        let config = CaptionBuilder.Configuration(maxCharactersPerLine: 20, maxLines: 1, maxCueDuration: 3)
        let cues = CaptionBuilder(configuration: config)
            .cues(for: words("the quick brown fox jumps over the lazy dog again and again"))
        checkInvariants(cues, config: config)
        #expect(cues.allSatisfy { $0.lines.count == 1 })
    }

    @Test func cueTextJoinsLines() {
        #expect(CaptionCue(start: 0, end: 1, lines: ["a b", "c"]).text == "a b c")
    }
}
