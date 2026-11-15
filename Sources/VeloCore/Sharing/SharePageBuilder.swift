import Foundation

/// Inputs required to generate a standalone static HTML share page.
public struct SharePageContext: Sendable {
    public var title: String
    public var mediaURL: URL
    public var isAudioOnly: Bool
    public var duration: Double
    public var recordedAt: Date
    public var transcript: Transcript?
    public var chapters: [ChapterMarker]

    public init(
        title: String,
        mediaURL: URL,
        isAudioOnly: Bool = false,
        duration: Double = 0,
        recordedAt: Date = Date(),
        transcript: Transcript? = nil,
        chapters: [ChapterMarker] = []
    ) {
        self.title = title
        self.mediaURL = mediaURL
        self.isAudioOnly = isAudioOnly
        self.duration = duration
        self.recordedAt = recordedAt
        self.transcript = transcript
        self.chapters = chapters
    }
}

/// Builds a lightweight, dependency-free HTML5 player page that can sit next to
/// the uploaded `.mp4` / `.m4a` in the user's own S3 / R2 / B2 bucket.
public enum SharePageBuilder {
    public static func htmlKey(forMediaKey key: String) -> String {
        let ns = key as NSString
        let base = ns.deletingPathExtension
        return "\(base).html"
    }

    public static func html(for context: SharePageContext) -> String {
        let title = escapeHTML(context.title)
        let mediaURL = escapeHTML(context.mediaURL.absoluteString)
        let dateText = escapeHTML(DateFormatter.localizedString(from: context.recordedAt, dateStyle: .medium, timeStyle: .short))
        let durationText = context.duration > 0 ? escapeHTML(DurationFormatter.string(seconds: context.duration)) : ""
        let metaLine = durationText.isEmpty ? dateText : "\(dateText) · \(durationText)"

        let cues = context.transcript.map { CaptionBuilder().cues(for: $0) } ?? []
        let mediaTag = context.isAudioOnly
            ? "<audio id=\"player\" controls preload=\"metadata\" src=\"\(mediaURL)\"></audio>"
            : "<video id=\"player\" controls playsinline preload=\"metadata\" src=\"\(mediaURL)\"></video>"

        let chaptersSection: String
        if context.chapters.isEmpty {
            chaptersSection = ""
        } else {
            let pills = context.chapters.sorted { $0.time < $1.time }.map { ch in
                let stamp = escapeHTML(DurationFormatter.string(seconds: ch.time))
                let chTitle = escapeHTML(ch.title)
                let start = String(format: "%.2f", ch.time)
                return "<button class=\"chapter\" data-start=\"\(start)\"><span class=\"ts\">\(stamp)</span> \(chTitle)</button>"
            }.joined(separator: "\n")
            chaptersSection = """
            <div class="chapters">
              \(pills)
            </div>
            """
        }

        let transcriptSection: String
        if cues.isEmpty {
            transcriptSection = ""
        } else {
            let rows = cues.map { cue in
                let stamp = escapeHTML(DurationFormatter.string(seconds: cue.start))
                let text = escapeHTML(cue.text)
                let start = String(format: "%.2f", cue.start)
                let end = String(format: "%.2f", cue.end)
                return "<button class=\"cue\" data-start=\"\(start)\" data-end=\"\(end)\"><span class=\"ts\">\(stamp)</span><span class=\"txt\">\(text)</span></button>"
            }.joined(separator: "\n")
            transcriptSection = """
            <aside class="transcript">
              <h2>Transcript</h2>
              <div class="cues">
                \(rows)
              </div>
            </aside>
            """
        }

        return """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>\(title) — Velo</title>
          <style>
            :root { color-scheme: dark; --bg: #0e1015; --card: #161922; --border: #262b38; --text: #f3f4f6; --muted: #9ca3af; --accent: #3b82f6; }
            * { box-sizing: border-box; }
            body { margin: 0; padding: 24px; background: var(--bg); color: var(--text); font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
            .wrap { max-width: 1120px; margin: 0 auto; display: grid; gap: 20px; grid-template-columns: minmax(0, 1fr); }
            @media (min-width: 900px) { .wrap.has-transcript { grid-template-columns: minmax(0, 2fr) 340px; align-items: start; } }
            .stage, .transcript { background: var(--card); border: 1px solid var(--border); border-radius: 14px; overflow: hidden; }
            video, audio { width: 100%; display: block; background: #000; }
            video { max-height: 72vh; }
            audio { padding: 20px; background: #11131a; }
            .bar { padding: 16px 20px; display: flex; flex-wrap: wrap; gap: 12px; align-items: center; justify-content: space-between; border-top: 1px solid var(--border); }
            h1 { font-size: 17px; margin: 0 0 4px; }
            .meta { font-size: 13px; color: var(--muted); }
            .btn { display: inline-block; padding: 8px 14px; border-radius: 8px; background: var(--accent); color: #fff; text-decoration: none; font-size: 13px; font-weight: 600; }
            .chapters { padding: 12px 20px; border-top: 1px solid var(--border); display: flex; flex-wrap: wrap; gap: 8px; }
            .chapter { background: rgba(255,255,255,0.05); border: 1px solid var(--border); border-radius: 999px; color: var(--text); padding: 6px 12px; font: inherit; font-size: 12px; cursor: pointer; display: inline-flex; align-items: center; gap: 6px; }
            .chapter:hover { background: rgba(59,130,246,0.16); border-color: rgba(59,130,246,0.5); }
            .chapter.active { background: rgba(59,130,246,0.22); border-color: var(--accent); }
            .transcript { padding: 16px; max-height: 78vh; display: flex; flex-direction: column; }
            .transcript h2 { font-size: 14px; margin: 0 0 12px; color: var(--muted); text-transform: uppercase; letter-spacing: 0.04em; }
            .cues { overflow-y: auto; display: flex; flex-direction: column; gap: 6px; }
            .cue { width: 100%; text-align: left; background: transparent; border: 1px solid transparent; border-radius: 8px; padding: 8px 10px; color: var(--text); cursor: pointer; display: flex; gap: 10px; font: inherit; font-size: 14px; line-height: 1.4; }
            .cue:hover { background: rgba(255,255,255,0.05); }
            .cue.active { background: rgba(59,130,246,0.16); border-color: rgba(59,130,246,0.45); }
            .ts { font-variant-numeric: tabular-nums; color: var(--accent); font-size: 12px; padding-top: 2px; flex-shrink: 0; }
          </style>
        </head>
        <body>
          <main class="wrap \(cues.isEmpty ? "" : "has-transcript")">
            <section class="stage">
              \(mediaTag)
              <div class="bar">
                <div>
                  <h1>\(title)</h1>
                  <div class="meta">\(metaLine)</div>
                </div>
                <a class="btn" href="\(mediaURL)" download>Download</a>
              </div>
              \(chaptersSection)
            </section>
            \(transcriptSection)
          </main>
          <script>
            (function() {
              const p = document.getElementById('player');
              const cues = Array.from(document.querySelectorAll('.cue'));
              const chapters = Array.from(document.querySelectorAll('.chapter'));
              cues.concat(chapters).forEach(btn => btn.addEventListener('click', () => {
                p.currentTime = parseFloat(btn.dataset.start || '0');
                p.play();
              }));
              if (p && (cues.length || chapters.length)) {
                p.addEventListener('timeupdate', () => {
                  const t = p.currentTime;
                  cues.forEach(c => {
                    const s = parseFloat(c.dataset.start || '0');
                    const e = parseFloat(c.dataset.end || '0');
                    c.classList.toggle('active', t >= s && t < e);
                  });
                  let activeIdx = -1;
                  chapters.forEach((ch, idx) => {
                    if (t >= parseFloat(ch.dataset.start || '0') - 0.1) activeIdx = idx;
                  });
                  chapters.forEach((ch, idx) => ch.classList.toggle('active', idx === activeIdx));
                });
              }
            })();
          </script>
        </body>
        </html>
        """
    }

    private static func escapeHTML(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
