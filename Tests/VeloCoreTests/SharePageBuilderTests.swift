import Foundation
import Testing
@testable import VeloCore

@Suite("SharePageBuilder")
struct SharePageBuilderTests {
    @Test func generatesEscapedPlayerPageWithSeekableTranscript() {
        let transcript = Transcript(
            locale: "en-US",
            duration: 12,
            words: [
                TranscriptWord(text: "Hello", start: 1.0, end: 1.5),
                TranscriptWord(text: "<script>alert(1)</script>", start: 2.0, end: 2.5),
            ]
        )
        let html = SharePageBuilder.html(for: SharePageContext(
            title: "My <Demo> & Walkthrough",
            mediaURL: URL(string: "https://cdn.example.com/velo/clip.mp4")!,
            isAudioOnly: false,
            duration: 12,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            transcript: transcript
        ))

        #expect(html.contains("<video id=\"player\""))
        #expect(html.contains("My &lt;Demo&gt; &amp; Walkthrough"))
        #expect(!html.contains("<script>alert(1)</script>"))
        #expect(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        #expect(html.contains("data-start=\"1.00\""))
        #expect(html.contains("https://cdn.example.com/velo/clip.mp4"))
    }

    @Test func mapsHTMLKeyAndMimeType() {
        #expect(SharePageBuilder.htmlKey(forMediaKey: "velo/2026/11/clip.mp4") == "velo/2026/11/clip.html")
        #expect(ObjectKeyBuilder.contentType(forFileNamed: "page.html") == "text/html; charset=utf-8")
    }
}
