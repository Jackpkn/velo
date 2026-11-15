import Foundation

/// Offline deterministic generator for recording titles and smart chapters from
/// active window transitions, clicks, UI element labels, and speech transcripts.
public enum RecordingTitleGenerator {
    /// Generates a concise, descriptive recording title (at most ~60 characters).
    public static func suggestTitle(log: InteractionLog?, transcript: Transcript?) -> String {
        if let spokenHeading = firstSpokenTopic(from: transcript) {
            return spokenHeading
        }

        if let log {
            let apps = uniqueAppNames(in: log.contextTimeline)
            let titles = log.contextTimeline.compactMap { cleanWindowTitle($0.windowTitle) }
            let primaryElement = log.events.compactMap { $0.targetElement?.title }.first { !$0.isEmpty }

            if let primaryApp = apps.first, let window = titles.first {
                return truncate("\(primaryApp) — \(window)", limit: 60)
            }
            if let primaryApp = apps.first, let element = primaryElement {
                return truncate("\(primaryApp) (\(element))", limit: 60)
            }
            if apps.count >= 2 {
                return truncate("\(apps[0]) to \(apps[1]) Walkthrough", limit: 60)
            }
            if let primaryApp = apps.first {
                return "\(primaryApp) Recording"
            }
        }
        return "Screen Walkthrough"
    }

    /// Combines user-placed chapters with inferred app-switch sections (when user
    /// has fewer than 2 explicit chapters), guaranteeing sorted unique timestamps.
    public static func buildChapters(log: InteractionLog?, transcript: Transcript?) -> [ChapterMarker] {
        var result = (log?.chapters ?? []).sorted { $0.time < $1.time }
        if result.count >= 2 {
            return deduplicated(result)
        }

        if let contexts = log?.contextTimeline {
            var lastChapterTime = -10.0
            for ctx in contexts {
                guard ctx.time - lastChapterTime >= 4.0 else { continue }
                let detail = cleanWindowTitle(ctx.windowTitle)
                let label = detail.map { "\(ctx.appName): \($0)" } ?? ctx.appName
                // Avoid colliding within 2s of an existing manual bookmark.
                if result.contains(where: { abs($0.time - ctx.time) < 2.0 }) { continue }
                result.append(ChapterMarker(time: ctx.time, title: truncate(label, limit: 48)))
                lastChapterTime = ctx.time
            }
        }

        if result.isEmpty, let firstWord = transcript?.words.first {
            result.append(ChapterMarker(time: max(0, firstWord.start), title: "Introduction"))
        }

        return deduplicated(result.sorted { $0.time < $1.time })
    }

    private static func firstSpokenTopic(from transcript: Transcript?) -> String? {
        guard let transcript, !transcript.words.isEmpty else { return nil }
        let words = transcript.words.prefix(12).map(\.text)
        var joined = words.joined(separator: " ")
            .replacingOccurrences(of: " ,", with: ",")
            .replacingOccurrences(of: " .", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let endSentence = joined.firstIndex(where: { $0 == "." || $0 == "?" || $0 == "!" }) {
            joined = String(joined[..<endSentence])
        }
        joined = joined.trimmingCharacters(in: .whitespacesAndNewlines)
        guard joined.count >= 8 else { return nil }
        return truncate(joined, limit: 58)
    }

    private static func uniqueAppNames(in contexts: [ContextSample]) -> [String] {
        var seen: Set<String> = []
        var names: [String] = []
        for ctx in contexts {
            let trimmed = ctx.appName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != "Velo", !seen.contains(trimmed) else { continue }
            seen.insert(trimmed)
            names.append(trimmed)
        }
        return names
    }

    private static func cleanWindowTitle(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 60 else { return trimmed.isEmpty ? nil : truncate(trimmed, limit: 36) }
        return trimmed
    }

    private static func truncate(_ string: String, limit: Int) -> String {
        guard string.count > limit else { return string }
        let idx = string.index(string.startIndex, offsetBy: max(1, limit - 1))
        return String(string[..<idx]).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static func deduplicated(_ markers: [ChapterMarker]) -> [ChapterMarker] {
        var unique: [ChapterMarker] = []
        for marker in markers {
            if let prev = unique.last, abs(prev.time - marker.time) < 1.0 {
                continue
            }
            unique.append(marker)
        }
        return unique
    }
}
