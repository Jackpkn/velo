import Foundation
import Testing
@testable import VeloCore

@Suite("Transcript")
struct TranscriptTests {
    private func w(_ text: String, _ start: Double, _ end: Double) -> TranscriptWord {
        TranscriptWord(text: text, start: start, end: end)
    }

    @Test func plainTextAttachesPunctuation() {
        let transcript = Transcript(locale: "en-US", duration: 5, words: [
            w("Hello", 0, 0.5), w(",", 0.5, 0.5), w("world", 0.6, 1), w("!", 1, 1),
            w("(", 1.2, 1.2), w("really", 1.2, 1.5), w(")", 1.5, 1.5), w("  ", 1.6, 1.6),
        ])
        #expect(transcript.plainText == "Hello, world! (really)")
    }

    @Test func emptyTranscript() {
        let transcript = Transcript(locale: "en-US", duration: 0, words: [])
        #expect(transcript.isEmpty)
        #expect(transcript.plainText == "")
        #expect(transcript.trimmed(start: 0, end: 10).words.isEmpty)
    }

    @Test func sidecarURLSitsNextToVideo() {
        let video = URL(fileURLWithPath: "/Users/me/Movies/Velo/Velo 2026-11-15 at 12.03.44.mp4")
        #expect(Transcript.sidecarURL(for: video).path == "/Users/me/Movies/Velo/Velo 2026-11-15 at 12.03.44.transcript.json")
        // Must not collide with the interaction sidecar.
        #expect(Transcript.sidecarURL(for: video) != RecordingLibrary.sidecarURL(for: video))
    }

    @Test func roundTripsThroughJSON() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("velo-\(UUID().uuidString).transcript.json")
        defer { try? FileManager.default.removeItem(at: url) }
        let transcript = Transcript(locale: "fr-FR", duration: 3.5, words: [w("Bonjour", 0.25, 0.75), w("à tous.", 0.8, 1.4)])
        try transcript.write(to: url)
        let loaded = try Transcript.read(from: url)
        #expect(loaded == transcript)
        #expect(loaded.version == Transcript.currentVersion)
    }

    @Test func trimmingKeepsWordsByMidpointAndRebases() throws {
        let transcript = Transcript(locale: "en-US", duration: 10, words: [
            w("before", 0, 1),
            w("straddleOut", 1.5, 2.4), // midpoint 1.95 < 2 → dropped
            w("straddleIn", 1.8, 2.6),  // midpoint 2.2 → kept, clamped to start
            w("inside", 3, 4),
            w("tail", 5.8, 6.4),        // midpoint 6.1 > 6 → dropped
            w("after", 7, 8),
        ])
        let trimmed = transcript.trimmed(start: 2, end: 6)
        #expect(trimmed.duration == 4)
        try #require(trimmed.words.count == 2)
        #expect(trimmed.words[0].text == "straddleIn")
        #expect(trimmed.words[0].start == 0)
        #expect(abs(trimmed.words[0].end - 0.6) < 1e-9)
        #expect(trimmed.words[1] == w("inside", 1, 2))
        #expect(trimmed.locale == "en-US")
    }

    @Test func trimmingInvertedRangeIsEmpty() {
        let transcript = Transcript(locale: "en-US", duration: 10, words: [w("a", 1, 2)])
        let trimmed = transcript.trimmed(start: 5, end: 3)
        #expect(trimmed.words.isEmpty)
        #expect(trimmed.duration == 0)
    }

    @Test func zeroDurationWordInsideTrimIsKept() {
        let transcript = Transcript(locale: "en-US", duration: 10, words: [w("blip", 3, 3)])
        #expect(transcript.trimmed(start: 2, end: 4).words == [w("blip", 1, 1)])
    }
}

@Suite("TranscriptAssembler")
struct TranscriptAssemblerTests {
    @Test func oneRunPerWordWithUntimedSpaces() {
        let words = TranscriptAssembler.words(from: [
            TimedFragment(text: "Hello", start: 0, end: 0.5),
            TimedFragment(text: " "),
            TimedFragment(text: "world", start: 0.6, end: 1.0),
            TimedFragment(text: ".", start: 1.0, end: 1.0),
        ])
        #expect(words == [
            TranscriptWord(text: "Hello", start: 0, end: 0.5),
            TranscriptWord(text: "world.", start: 0.6, end: 1.0),
        ])
    }

    @Test func multiWordRunSplitsTimeByCharacters() throws {
        let words = TranscriptAssembler.words(from: [TimedFragment(text: "ab cd", start: 0, end: 4)])
        try #require(words.count == 2)
        #expect(words[0] == TranscriptWord(text: "ab", start: 0, end: 2))
        #expect(words[1] == TranscriptWord(text: "cd", start: 2, end: 4))
    }

    @Test func wordSpanningRunsUnionsTimes() {
        let words = TranscriptAssembler.words(from: [
            TimedFragment(text: "trans", start: 1, end: 1.4),
            TimedFragment(text: "cribe ", start: 1.4, end: 2),
            TimedFragment(text: "it", start: 2.1, end: 2.3),
        ])
        #expect(words == [
            TranscriptWord(text: "transcribe", start: 1, end: 2),
            TranscriptWord(text: "it", start: 2.1, end: 2.3),
        ])
    }

    @Test func untimedWordsInheritNeighbourTimes() {
        let words = TranscriptAssembler.words(from: [
            TimedFragment(text: "first "),
            TimedFragment(text: "second", start: 2, end: 3),
            TimedFragment(text: " third"),
        ])
        #expect(words == [
            TranscriptWord(text: "first", start: 2, end: 2),
            TranscriptWord(text: "second", start: 2, end: 3),
            TranscriptWord(text: "third", start: 3, end: 3),
        ])
    }

    @Test func invalidTimesAreIgnoredAndClamped() {
        let words = TranscriptAssembler.words(from: [
            TimedFragment(text: "nan", start: .nan, end: 1),
            TimedFragment(text: " neg", start: -1, end: 0.5),
            TimedFragment(text: " backwards", start: 3, end: 2),
        ])
        #expect(words == [
            TranscriptWord(text: "nan", start: 0, end: 0),
            TranscriptWord(text: "neg", start: 0, end: 0.5),
            TranscriptWord(text: "backwards", start: 3, end: 3),
        ])
    }

    @Test func emptyAndWhitespaceOnlyInput() {
        #expect(TranscriptAssembler.words(from: []).isEmpty)
        #expect(TranscriptAssembler.words(from: [TimedFragment(text: "  \n ", start: 0, end: 1)]).isEmpty)
    }
}
