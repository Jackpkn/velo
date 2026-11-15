import Foundation
import Testing
@testable import VeloCore

@Suite("SubtitleFormatter")
struct SubtitleFormatterTests {
    private let cues = [
        CaptionCue(start: 1.5, end: 3.25, lines: ["Hello there,", "and welcome."]),
        CaptionCue(start: 62.345, end: 3_725.9999, lines: ["Tom & Jerry <3 --> fun"]),
    ]

    @Test func timestamps() {
        #expect(SubtitleFormatter.timestamp(0, separator: ",") == "00:00:00,000")
        #expect(SubtitleFormatter.timestamp(62.345, separator: ",") == "00:01:02,345")
        #expect(SubtitleFormatter.timestamp(62.345, separator: ".") == "00:01:02.345")
        #expect(SubtitleFormatter.timestamp(3_599.9996, separator: ".") == "01:00:00.000") // rounds up across units
        #expect(SubtitleFormatter.timestamp(360_000, separator: ",") == "100:00:00,000")
        #expect(SubtitleFormatter.timestamp(-3, separator: ",") == "00:00:00,000")
        #expect(SubtitleFormatter.timestamp(.nan, separator: ",") == "00:00:00,000")
    }

    @Test func srt() {
        let expected = """
        1
        00:00:01,500 --> 00:00:03,250
        Hello there,
        and welcome.

        2
        00:01:02,345 --> 01:02:06,000
        Tom & Jerry <3 --> fun


        """
        #expect(SubtitleFormatter.srt(cues) == expected)
    }

    @Test func webVTTEscapesMarkup() {
        let expected = """
        WEBVTT

        00:00:01.500 --> 00:00:03.250
        Hello there,
        and welcome.

        00:01:02.345 --> 01:02:06.000
        Tom &amp; Jerry &lt;3 --&gt; fun


        """
        #expect(SubtitleFormatter.webVTT(cues) == expected)
    }

    @Test func plainText() {
        #expect(SubtitleFormatter.plainText(cues) == "Hello there, and welcome.\nTom & Jerry <3 --> fun\n")
    }

    @Test func emptyCueLists() {
        #expect(SubtitleFormatter.srt([]) == "")
        #expect(SubtitleFormatter.webVTT([]) == "WEBVTT\n\n")
        #expect(SubtitleFormatter.plainText([]) == "")
    }

    @Test func skipsEmptyCuesAndKeepsNumberingContiguous() {
        let srt = SubtitleFormatter.srt([
            CaptionCue(start: 0, end: 1, lines: ["", "  "]),
            CaptionCue(start: 1, end: 2, lines: ["", "kept"]),
            CaptionCue(start: 2, end: 3, lines: ["multi\nline"]),
        ])
        #expect(srt == "1\n00:00:01,000 --> 00:00:02,000\nkept\n\n2\n00:00:02,000 --> 00:00:03,000\nmulti line\n\n")
    }

    @Test func formatDispatchAndExtensions() {
        #expect(SubtitleFormatter.string(for: cues, format: .srt) == SubtitleFormatter.srt(cues))
        #expect(SubtitleFormatter.string(for: cues, format: .webVTT) == SubtitleFormatter.webVTT(cues))
        #expect(SubtitleFormatter.string(for: cues, format: .plainText) == SubtitleFormatter.plainText(cues))
        #expect(SubtitleFormatter.srt(cues).hasSuffix("\n\n"))
        #expect(SubtitleFormat.allCases.map(\.fileExtension) == ["srt", "vtt", "txt"])
    }

    @Test func endToEndFromWords() {
        let words = [
            TranscriptWord(text: "Welcome", start: 0.2, end: 0.6),
            TranscriptWord(text: "to", start: 0.65, end: 0.75),
            TranscriptWord(text: "Velo.", start: 0.8, end: 1.2),
            TranscriptWord(text: "Let's", start: 2.0, end: 2.3),
            TranscriptWord(text: "start.", start: 2.35, end: 2.7),
        ]
        let srt = SubtitleFormatter.srt(CaptionBuilder().cues(for: words))
        #expect(srt == "1\n00:00:00,200 --> 00:00:01,200\nWelcome to Velo.\n\n2\n00:00:02,000 --> 00:00:02,800\nLet's start.\n\n")
    }
}
