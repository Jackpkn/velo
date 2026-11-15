import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import VeloCore

@Suite("Agent prompt & MCP")
struct AgentAndMCPTests {
    private func host(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }

    @Test func contextTimelineDeduplicatesAndSurvivesTrim() {
        var timeline = RecordingTimeline()
        timeline.start(at: host(10))
        let rawContexts = [
            RawContextSample(hostTime: host(10), appName: "Chrome", bundleID: "com.google.Chrome", windowTitle: "Issue #42", url: "https://github.com/org/repo/issues/42"),
            RawContextSample(hostTime: host(11), appName: "Chrome", bundleID: "com.google.Chrome", windowTitle: "Issue #42", url: "https://github.com/org/repo/issues/42"),
            RawContextSample(hostTime: host(13), appName: "Xcode", bundleID: "com.apple.dt.Xcode", windowTitle: "ContentView.swift", url: nil),
        ]
        let log = InteractionMapper.makeLog(
            from: [],
            contexts: rawContexts,
            timeline: timeline,
            captureRect: CGRect(x: 0, y: 0, width: 1000, height: 600),
            duration: 6
        )
        #expect(log.contextTimeline.count == 2)
        #expect(log.contextTimeline[0].url == "https://github.com/org/repo/issues/42")

        // Trimming 2...5 keeps the active context at t=2 (Chrome) at time 0 and Xcode transition at t=1.
        let trimmed = log.trimmed(start: 2, end: 5)
        #expect(trimmed.contextTimeline.count == 2)
        #expect(trimmed.contextTimeline[0].time == 0)
        #expect(trimmed.contextTimeline[0].appName == "Chrome")
        #expect(trimmed.contextTimeline[1].time == 1)
        #expect(trimmed.contextTimeline[1].appName == "Xcode")
    }

    @Test func promptBuilderFormatsWalkthroughWithURLsAndKeyframes() {
        let rec = Recording(
            url: URL(fileURLWithPath: "/tmp/Bug Report.mp4"),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            fileSize: 1024
        )
        let log = InteractionLog(
            captureSize: CGSize(width: 1440, height: 900),
            duration: 5,
            events: [InteractionEvent(time: 1.2, x: 0.5, y: 0.25, kind: .leftClick)],
            contextTimeline: [
                ContextSample(time: 0, appName: "Chrome", windowTitle: "Checkout", url: "https://app.example.com/checkout"),
            ]
        )
        let transcript = Transcript(
            locale: "en-US",
            duration: 5,
            words: [
                TranscriptWord(text: "Click", start: 0.5, end: 0.9),
                TranscriptWord(text: "pay", start: 1.0, end: 1.3),
                TranscriptWord(text: "fails.", start: 1.4, end: 1.8),
            ]
        )
        let keyframes = [
            AgentKeyframe(
                time: 1.2, reason: "Click in Chrome",
                imagePath: "/tmp/keyframes/keyframe_01.jpg",
                clickX: 0.5, clickY: 0.25, appName: "Chrome", url: "https://app.example.com/checkout"
            ),
        ]
        let prompt = AgentPromptBuilder.build(
            recording: rec,
            duration: 5,
            log: log,
            transcript: transcript,
            keyframes: keyframes,
            options: AgentPromptOptions(userGoal: "Fix the checkout 500 error")
        )

        #expect(prompt.contains("Fix the checkout 500 error"))
        #expect(prompt.contains("https://app.example.com/checkout"))
        #expect(prompt.contains("(720, 225) pt"))
        #expect(prompt.contains("/tmp/keyframes/keyframe_01.jpg"))
        #expect(prompt.contains("Click pay fails."))
    }

    @Test func extractsKeyframesFromVideo() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-kf-\(UUID().uuidString)")
        let videoURL = dir.appendingPathComponent("demo.mp4")
        let outDir = dir.appendingPathComponent("frames")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try await recordMiniVideo(to: videoURL, durationSeconds: 2)
        let log = InteractionLog(
            captureSize: CGSize(width: 320, height: 240),
            duration: 2,
            events: [InteractionEvent(time: 0.5, x: 0.5, y: 0.5, kind: .leftClick)],
            contextTimeline: [ContextSample(time: 0, appName: "Safari", url: "https://example.com")]
        )
        let frames = try await KeyframeExtractor.extract(from: videoURL, log: log, to: outDir)
        #expect(!frames.isEmpty)
        for frame in frames {
            #expect(FileManager.default.fileExists(atPath: frame.imagePath))
        }
    }

    @Test func mcpServerHandlesProtocolAndAllTools() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-mcp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let library = RecordingLibrary(directory: dir)
        try library.prepare()
        let recURL = dir.appendingPathComponent("Demo Bug.mp4")
        try await recordMiniVideo(to: recURL, durationSeconds: 1.5)

        let log = InteractionLog(
            captureSize: CGSize(width: 320, height: 240),
            duration: 1.5,
            events: [InteractionEvent(time: 0.4, x: 0.25, y: 0.5, kind: .leftClick)],
            contextTimeline: [ContextSample(time: 0, appName: "Chrome", url: "https://localhost:3000/login")]
        )
        try log.write(to: RecordingLibrary.sidecarURL(for: recURL))

        let transcript = Transcript(locale: "en-US", duration: 1.5, words: [
            TranscriptWord(text: "Login", start: 0.1, end: 0.4),
            TranscriptWord(text: "button", start: 0.5, end: 0.8),
            TranscriptWord(text: "broken", start: 0.9, end: 1.2),
        ])
        try transcript.write(to: Transcript.sidecarURL(for: recURL))

        let server = VeloMCPServer(libraryDirectory: dir)

        // 1. Initialize & notification
        let initResp = try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#))
        #expect(initResp.contains(#""name":"velo-mcp""#))
        #expect(await server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)

        // 2. tools/list
        let listToolsResp = try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        #expect(listToolsResp.contains("list_recordings"))
        #expect(listToolsResp.contains("build_agent_prompt"))
        #expect(listToolsResp.contains("search_transcripts"))

        // 3. list_recordings with query
        let listResp = try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_recordings","arguments":{"query":"localhost:3000"}}}"#))
        #expect(listResp.contains("Demo Bug"))

        // 4. get_recording_context
        let ctxResp = try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"get_recording_context","arguments":{"recording":"Demo Bug"}}}"#))
        #expect(ctxResp.contains("localhost:3000"))

        // 5. build_agent_prompt (extracts keyframe + returns prompt)
        let promptResp = try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"build_agent_prompt","arguments":{"recording":"Demo Bug","goal":"Repair login submit","extractKeyframes":true}}}"#))
        #expect(promptResp.contains("Repair login submit"))
        #expect(promptResp.contains("keyframe_01.jpg"))

        // 6. search_transcripts
        let searchResp = try #require(await server.handleLine(#"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"search_transcripts","arguments":{"query":"broken"}}}"#))
        #expect(searchResp.contains("Login button broken"))
    }

    private func recordMiniVideo(to output: URL, durationSeconds: Double) async throws {
        let capture = FileManager.default.temporaryDirectory.appendingPathComponent("velo-kf-raw-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: capture) }

        let queue = DispatchQueue(label: "test.agent.capture")
        let writer = try CaptureWriter(
            configuration: .init(outputURL: capture, width: 320, height: 240, frameRate: 30, codec: .h264, audioSources: []),
            queue: queue
        )
        let totalFrames = Int((durationSeconds * 30).rounded())
        for f in 0..<totalFrames {
            let pts = CMTime(seconds: 100 + Double(f) / 30.0, preferredTimescale: 48_000)
            queue.sync { writer.appendVideo(Synth.video(pts: pts)) }
            try await Task.sleep(for: .milliseconds(1))
        }
        _ = try await writer.finish(at: CMTime(seconds: 100 + durationSeconds, preferredTimescale: 48_000))
        try await MediaProcessor.finalize(capture: capture, to: output)
    }
}
