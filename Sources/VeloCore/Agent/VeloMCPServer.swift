import AVFoundation
import Foundation

/// Model Context Protocol (MCP) JSON-RPC 2.0 request router for Velo's library.
///
/// Exposes local recordings, spoken transcripts, click/app/URL context timelines,
/// and structured Agent Prompts to MCP-compatible AI coding agents (Claude Code,
/// Cursor, Antigravity, Codex) over stdio.
public struct VeloMCPServer: Sendable {
    public static let protocolVersion = "2024-11-05"

    private let libraryDirectory: URL
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    public init(libraryDirectory: URL = RecordingLibrary.defaultDirectory) {
        self.libraryDirectory = libraryDirectory
    }

    /// Processes a single JSON-RPC 2.0 request line and returns a JSON response line
    /// (`nil` for notifications that expect no reply).
    public func handleLine(_ rawLine: String) async -> String? {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return nil }

        let object: [String: Any]
        do {
            guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return encodeResponse(id: nil, result: nil, error: (-32600, "Invalid Request"))
            }
            object = parsed
        } catch {
            return encodeResponse(id: nil, result: nil, error: (-32700, "Parse error: \(error.localizedDescription)"))
        }

        let id = object["id"]
        guard let method = object["method"] as? String else {
            return id == nil ? nil : encodeResponse(id: id, result: nil, error: (-32600, "Missing method"))
        }

        // JSON-RPC notifications (e.g. `notifications/initialized`) have no `id`.
        if id == nil || id is NSNull {
            return nil
        }

        let params = object["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let result: [String: Any] = [
                "protocolVersion": Self.protocolVersion,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "velo-mcp", "version": "1.0.0"],
            ]
            return encodeResponse(id: id, result: result, error: nil)

        case "ping":
            return encodeResponse(id: id, result: [String: Any](), error: nil)

        case "tools/list":
            return encodeResponse(id: id, result: ["tools": Self.toolDefinitions], error: nil)

        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            let toolResult = await callTool(name: name, arguments: args)
            return encodeResponse(id: id, result: toolResult, error: nil)

        default:
            return encodeResponse(id: id, result: nil, error: (-32601, "Method not found: \(method)"))
        }
    }

    // MARK: - Tool Catalog

    static let toolDefinitions: [[String: Any]] = [
        [
            "name": "list_recordings",
            "description": "List recent Velo recordings stored locally with metadata, transcript availability, click count, and visited apps/URLs.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "query": ["type": "string", "description": "Optional case-insensitive filter matched against title, app names, URLs, or transcript text."],
                    "limit": ["type": "integer", "description": "Maximum number of recordings to return (default 20)."],
                ],
            ],
        ],
        [
            "name": "get_recording_context",
            "description": "Inspect one Velo recording: duration, visited apps/windows/URLs, click events, and full transcript cues.",
            "inputSchema": [
                "type": "object",
                "required": ["recording"],
                "properties": [
                    "recording": ["type": "string", "description": "Recording file path, filename, or title (e.g. 'Velo 2026-11-15 at 12.03.44')."],
                ],
            ],
        ],
        [
            "name": "build_agent_prompt",
            "description": "Package a Velo recording's clicks, active apps/URLs, spoken transcript, and optional JPEG keyframe screenshots into a ready-to-run Markdown prompt for any coding agent.",
            "inputSchema": [
                "type": "object",
                "required": ["recording"],
                "properties": [
                    "recording": ["type": "string", "description": "Recording file path, filename, or title."],
                    "goal": ["type": "string", "description": "Optional short description of the task you want the agent to perform."],
                    "extractKeyframes": ["type": "boolean", "description": "Extract JPEG screenshots at click/context moments (default true)."],
                    "maxKeyframes": ["type": "integer", "description": "Maximum number of keyframe screenshots to extract (default 8)."],
                ],
            ],
        ],
        [
            "name": "search_transcripts",
            "description": "Search spoken transcripts across all Velo recordings and return matching timestamps and snippets.",
            "inputSchema": [
                "type": "object",
                "required": ["query"],
                "properties": [
                    "query": ["type": "string", "description": "Text to search for across transcripts."],
                    "limit": ["type": "integer", "description": "Maximum number of hits to return (default 20)."],
                ],
            ],
        ],
    ]

    // MARK: - Tool Execution

    private func callTool(name: String, arguments: [String: Any]) async -> [String: Any] {
        let library = RecordingLibrary(directory: libraryDirectory)
        switch name {
        case "list_recordings":
            return await listRecordings(library: library, arguments: arguments)
        case "get_recording_context":
            return await getRecordingContext(library: library, arguments: arguments)
        case "build_agent_prompt":
            return await buildAgentPrompt(library: library, arguments: arguments)
        case "search_transcripts":
            return searchTranscripts(library: library, arguments: arguments)
        default:
            return toolError("Unknown tool: \(name)")
        }
    }

    private func listRecordings(library: RecordingLibrary, arguments: [String: Any]) async -> [String: Any] {
        let limit = max(1, (arguments["limit"] as? Int) ?? 20)
        let query = (arguments["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let all: [Recording]
        do {
            all = try library.recordings()
        } catch {
            return toolError("Could not read recordings directory: \(error.localizedDescription)")
        }

        let formatter = ISO8601DateFormatter()
        var items: [[String: Any]] = []

        for rec in all {
            let log = try? InteractionLog.read(from: rec.sidecarURL)
            let transcript = try? Transcript.read(from: Transcript.sidecarURL(for: rec.url))

            if let query, !query.isEmpty {
                let haystack = ([
                    rec.title,
                    transcript?.plainText ?? "",
                ] + (log?.contextTimeline.flatMap { [$0.appName, $0.windowTitle ?? "", $0.url ?? ""] } ?? []))
                    .joined(separator: " ")
                    .lowercased()
                if !haystack.contains(query) { continue }
            }

            let apps = Array(Set(log?.contextTimeline.map(\.appName) ?? [])).sorted()
            let urls = Array(Set(log?.contextTimeline.compactMap(\.url) ?? [])).sorted()
            let duration = log?.duration ?? transcript?.duration

            var entry: [String: Any] = [
                "title": rec.title,
                "path": rec.url.path,
                "createdAt": formatter.string(from: rec.createdAt),
                "fileSizeBytes": rec.fileSize,
                "isAudioOnly": rec.isAudioOnly,
                "hasTranscript": transcript != nil && !(transcript?.isEmpty ?? true),
                "clickCount": log?.events.count ?? 0,
                "keystrokeCount": log?.keystrokes.count ?? 0,
                "chapterCount": log?.chapters.count ?? 0,
                "apps": apps,
                "urls": urls,
            ]
            if let duration { entry["durationSeconds"] = duration }
            items.append(entry)
            if items.count >= limit { break }
        }

        return toolJSON(["recordings": items, "directory": libraryDirectory.path])
    }

    private func getRecordingContext(library: RecordingLibrary, arguments: [String: Any]) async -> [String: Any] {
        guard let identifier = arguments["recording"] as? String,
              let recording = findRecording(identifier, in: library) else {
            return toolError("Recording not found.")
        }

        let log = try? InteractionLog.read(from: recording.sidecarURL)
        let edit = try? EditSettings.read(from: EditSettings.sidecarURL(for: recording.url))
        let transcript = try? Transcript.read(from: Transcript.sidecarURL(for: recording.url))
        let duration = await loadDuration(of: recording.url) ?? log?.duration ?? transcript?.duration ?? 0
        let chapters = edit?.chapters ?? log?.chapters ?? []

        var payload: [String: Any] = [
            "title": recording.title,
            "suggestedTitle": RecordingTitleGenerator.suggestTitle(log: log, transcript: transcript),
            "path": recording.url.path,
            "createdAt": ISO8601DateFormatter().string(from: recording.createdAt),
            "durationSeconds": duration,
            "isAudioOnly": recording.isAudioOnly,
        ]
        if !chapters.isEmpty {
            payload["chapters"] = chapters.map { ["time": $0.time, "title": $0.title] as [String: Any] }
        }
        if let log, let data = try? encoder.encode(log),
           let json = try? JSONSerialization.jsonObject(with: data) {
            payload["interactions"] = json
        }
        if let transcript {
            payload["transcript"] = [
                "locale": transcript.locale,
                "text": transcript.plainText,
                "cues": CaptionBuilder().cues(for: transcript).map {
                    ["start": $0.start, "end": $0.end, "text": $0.text] as [String: Any]
                },
            ] as [String: Any]
        }
        return toolJSON(payload)
    }

    private func buildAgentPrompt(library: RecordingLibrary, arguments: [String: Any]) async -> [String: Any] {
        guard let identifier = arguments["recording"] as? String,
              let recording = findRecording(identifier, in: library) else {
            return toolError("Recording not found.")
        }

        let log = try? InteractionLog.read(from: recording.sidecarURL)
        let transcript = try? Transcript.read(from: Transcript.sidecarURL(for: recording.url))
        let duration = await loadDuration(of: recording.url) ?? log?.duration ?? transcript?.duration

        let extract = (arguments["extractKeyframes"] as? Bool) ?? true
        let maxFrames = (arguments["maxKeyframes"] as? Int) ?? 8
        var keyframes: [AgentKeyframe] = []
        if extract && !recording.isAudioOnly {
            let dir = KeyframeExtractor.keyframesDirectory(for: recording.url, library: library)
            keyframes = (try? await KeyframeExtractor.extract(
                from: recording.url,
                log: log,
                to: dir,
                request: .init(maxKeyframes: maxFrames)
            )) ?? []
        }

        let options = AgentPromptOptions(userGoal: arguments["goal"] as? String)
        let prompt = AgentPromptBuilder.build(
            recording: recording,
            duration: duration,
            log: log,
            transcript: transcript,
            keyframes: keyframes,
            options: options
        )
        return [
            "content": [["type": "text", "text": prompt]],
            "isError": false,
        ]
    }

    private func searchTranscripts(library: RecordingLibrary, arguments: [String: Any]) -> [String: Any] {
        guard let rawQuery = arguments["query"] as? String else {
            return toolError("Missing required parameter: query")
        }
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return toolError("Query must not be empty.") }
        let limit = max(1, (arguments["limit"] as? Int) ?? 20)

        let recordings = (try? library.recordings()) ?? []
        var hits: [[String: Any]] = []

        for rec in recordings {
            guard let transcript = try? Transcript.read(from: Transcript.sidecarURL(for: rec.url)),
                  !transcript.isEmpty else { continue }
            for cue in CaptionBuilder().cues(for: transcript) where cue.text.lowercased().contains(query) {
                hits.append([
                    "title": rec.title,
                    "path": rec.url.path,
                    "timeSeconds": cue.start,
                    "timestamp": DurationFormatter.string(seconds: cue.start),
                    "snippet": cue.text,
                ])
                if hits.count >= limit { break }
            }
            if hits.count >= limit { break }
        }

        return toolJSON(["query": rawQuery, "hits": hits])
    }

    // MARK: - Helpers

    private func findRecording(_ identifier: String, in library: RecordingLibrary) -> Recording? {
        let recordings = (try? library.recordings()) ?? []
        let target = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exactPath = recordings.first(where: { $0.url.path == target }) { return exactPath }
        if let exactFile = recordings.first(where: { $0.url.lastPathComponent == target || $0.title == target }) {
            return exactFile
        }
        let lowered = target.lowercased()
        return recordings.first { $0.title.lowercased().contains(lowered) }
    }

    private func loadDuration(of url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration), duration.isNumeric else { return nil }
        return duration.seconds
    }

    private func toolJSON(_ payload: [String: Any]) -> [String: Any] {
        let text: String
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            text = str
        } else {
            text = "{}"
        }
        return [
            "content": [["type": "text", "text": text]],
            "isError": false,
        ]
    }

    private func toolError(_ message: String) -> [String: Any] {
        [
            "content": [["type": "text", "text": message]],
            "isError": true,
        ]
    }

    private func encodeResponse(id: Any?, result: Any?, error: (Int, String)?) -> String? {
        var envelope: [String: Any] = ["jsonrpc": "2.0"]
        if let id { envelope["id"] = id } else { envelope["id"] = NSNull() }
        if let error {
            envelope["error"] = ["code": error.0, "message": error.1]
        } else if let result {
            envelope["result"] = result
        }
        guard let data = try? JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else { return nil }
        return string
    }
}
