import Foundation

/// A video frame extracted to disk for visual inspection by an AI coding agent.
public struct AgentKeyframe: Codable, Equatable, Sendable {
    public var time: Double
    public var reason: String
    public var imagePath: String
    public var clickX: Double?
    public var clickY: Double?
    public var appName: String?
    public var url: String?

    public init(
        time: Double,
        reason: String,
        imagePath: String,
        clickX: Double? = nil,
        clickY: Double? = nil,
        appName: String? = nil,
        url: String? = nil
    ) {
        self.time = time
        self.reason = reason
        self.imagePath = imagePath
        self.clickX = clickX
        self.clickY = clickY
        self.appName = appName
        self.url = url
    }
}

public struct AgentPromptOptions: Equatable, Sendable {
    public var userGoal: String?
    public var includeTranscript: Bool

    public init(userGoal: String? = nil, includeTranscript: Bool = true) {
        self.userGoal = userGoal
        self.includeTranscript = includeTranscript
    }
}

/// Packages a recording's spoken transcript, active app/window/URL trail,
/// normalized click stream, and optional extracted keyframe screenshots into
/// a structured Markdown prompt ready for any AI coding agent.
public enum AgentPromptBuilder {
    public static func build(
        recording: Recording,
        duration: Double?,
        log: InteractionLog?,
        transcript: Transcript?,
        keyframes: [AgentKeyframe] = [],
        options: AgentPromptOptions = .init()
    ) -> String {
        var sections: [String] = []
        let resolvedDuration = duration ?? log?.duration ?? transcript?.duration ?? 0

        // 1. Header & metadata
        var meta: [String] = [
            "# Velo Recording Context: \(recording.title)",
            "",
            "- **File:** `\(recording.url.path)`",
            "- **Recorded:** \(ISO8601DateFormatter().string(from: recording.createdAt))",
            "- **Duration:** \(DurationFormatter.string(seconds: resolvedDuration))",
        ]
        if let log, log.captureWidth > 0, log.captureHeight > 0 {
            meta.append("- **Capture Size:** \(Int(log.captureWidth.rounded())) × \(Int(log.captureHeight.rounded())) pt")
        }
        if let log {
            meta.append("- **Clicks Captured:** \(log.events.count)")
            if !log.keystrokes.isEmpty {
                let shortcutCount = log.keystrokes.filter(\.isShortcut).count
                meta.append("- **Keystrokes Captured:** \(log.keystrokes.count) (\(shortcutCount) shortcuts)")
            }
        }
        sections.append(meta.joined(separator: "\n"))

        // 2. Optional user task / instructions
        if let goal = options.userGoal?.trimmingCharacters(in: .whitespacesAndNewlines), !goal.isEmpty {
            sections.append("## Requested Task\n\n\(goal)")
        }

        // 2b. Chapters (if marked)
        if let chapters = log?.chapters, !chapters.isEmpty {
            let chapterLines = ["## Chapters", ""] + chapters.map {
                "- `[\(DurationFormatter.string(seconds: $0.time))]` \($0.title)"
            }
            sections.append(chapterLines.joined(separator: "\n"))
        }

        // 3. Visited Apps, Windows & URLs
        if let contexts = log?.contextTimeline, !contexts.isEmpty {
            var seen = Set<String>()
            var lines: [String] = ["## Apps, Windows & URLs Visited", ""]
            for ctx in contexts {
                let descriptor = formatContext(ctx)
                if seen.insert(descriptor).inserted {
                    lines.append("- `[\(DurationFormatter.string(seconds: ctx.time))]` \(descriptor)")
                }
            }
            sections.append(lines.joined(separator: "\n"))
        }

        // 4. Chronological timeline (context switches, clicks, keyframes, speech cues)
        let events = timelineEntries(log: log, transcript: transcript, keyframes: keyframes)
        if !events.isEmpty {
            var lines = ["## Chronological Walkthrough", ""]
            for entry in events {
                lines.append(entry.line)
            }
            sections.append(lines.joined(separator: "\n"))
        }

        // 5. Keyframe file index
        if !keyframes.isEmpty {
            var lines = ["## Keyframe Screenshots", ""]
            for (idx, kf) in keyframes.enumerated() {
                var detail = "`[\(DurationFormatter.string(seconds: kf.time))]` \(kf.reason)"
                if let url = kf.url { detail += " — \(url)" }
                lines.append("\(idx + 1). \(detail): `\(kf.imagePath)`")
            }
            sections.append(lines.joined(separator: "\n"))
        }

        // 6. Full transcript
        if options.includeTranscript, let transcript, !transcript.isEmpty {
            sections.append("## Full Spoken Transcript\n\n\(transcript.plainText)")
        }

        // 7. Clear handoff note for the receiving agent
        sections.append("""
        ## Agent Instructions

        Use the walkthrough timeline, visited URLs/apps, spoken narration, and keyframe screenshots above as primary context for what the user demonstrated and asked for.
        """.trimmingCharacters(in: .whitespacesAndNewlines))

        return sections.joined(separator: "\n\n")
    }

    // MARK: - Helpers

    private struct TimelineEntry {
        var time: Double
        var order: Int
        var line: String
    }

    private static func timelineEntries(
        log: InteractionLog?,
        transcript: Transcript?,
        keyframes: [AgentKeyframe]
    ) -> [TimelineEntry] {
        var entries: [TimelineEntry] = []

        if let log {
            for ctx in log.contextTimeline {
                entries.append(TimelineEntry(
                    time: ctx.time,
                    order: 0,
                    line: "- `[\(DurationFormatter.string(seconds: ctx.time))]` **Context:** \(formatContext(ctx))"
                ))
            }

            for click in log.events {
                let kindLabel = click.kind == .rightClick ? "Right-click" : "Click"
                let norm = String(format: "(%.2f, %.2f)", click.x, click.y)
                var detail = "\(kindLabel)"
                if let target = click.targetElement {
                    detail += " on `\(target.displayLabel)`"
                }
                detail += " at normalized \(norm)"
                if log.captureWidth > 0, log.captureHeight > 0 {
                    let px = Int((click.x * log.captureWidth).rounded())
                    let py = Int((click.y * log.captureHeight).rounded())
                    detail += " / (\(px), \(py)) pt"
                }
                if let ctx = activeContext(at: click.time, in: log.contextTimeline) {
                    detail += " in **\(ctx.appName)**"
                    if let url = ctx.url { detail += " (`\(url)`)" }
                }
                entries.append(TimelineEntry(
                    time: click.time,
                    order: 1,
                    line: "- `[\(DurationFormatter.string(seconds: click.time))]` **\(detail)**"
                ))
            }

            for keystroke in log.keystrokes where keystroke.isShortcut {
                entries.append(TimelineEntry(
                    time: keystroke.time,
                    order: 1,
                    line: "- `[\(DurationFormatter.string(seconds: keystroke.time))]` **Shortcut:** `\(keystroke.label)`"
                ))
            }
        }

        for kf in keyframes {
            entries.append(TimelineEntry(
                time: kf.time,
                order: 2,
                line: "- `[\(DurationFormatter.string(seconds: kf.time))]` **Screenshot:** `\(kf.imagePath)` (\(kf.reason))"
            ))
        }

        if let transcript, !transcript.isEmpty {
            for cue in CaptionBuilder().cues(for: transcript) {
                entries.append(TimelineEntry(
                    time: cue.start,
                    order: 3,
                    line: "- `[\(DurationFormatter.string(seconds: cue.start))]` *Say:* \"\(cue.text)\""
                ))
            }
        }

        return entries.sorted {
            if abs($0.time - $1.time) > 0.001 { return $0.time < $1.time }
            return $0.order < $1.order
        }
    }

    public static func activeContext(at time: Double, in timeline: [ContextSample]) -> ContextSample? {
        timeline.last { $0.time <= time + 0.05 } ?? timeline.first
    }

    private static func formatContext(_ ctx: ContextSample) -> String {
        var parts = ["**\(ctx.appName)**"]
        if let title = ctx.windowTitle, !title.isEmpty {
            parts.append("“\(title)”")
        }
        if let url = ctx.url, !url.isEmpty {
            parts.append("(`\(url)`)")
        }
        return parts.joined(separator: " ")
    }
}
