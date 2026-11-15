import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import VeloCore

@Suite("Advanced features & backward compatibility")
struct AdvancedFeaturesTests {
    @Test func keptSegmentPlannerHandlesMultiCutsAndSpeedRamps() {
        var settings = EditSettings()
        settings.trimStart = 1.0
        settings.trimEnd = 11.0
        settings.cutRanges = [
            CutRange(start: 3.0, end: 5.0),
            CutRange(start: 4.5, end: 6.0), // overlaps & merges -> 3...6 removed (3s)
        ]
        settings.speedSegments = [
            SpeedSegment(start: 6.0, end: 10.0, rate: 2.0), // 4s source -> 2s edited
        ]

        let plan = KeptSegmentPlanner.plan(sourceDuration: 12.0, settings: settings)
        // Kept: 1...3 (2s @ 1x = 2s), 6...10 (4s @ 2x = 2s), 10...11 (1s @ 1x = 1s) -> 5s total
        #expect(abs(plan.totalEditedDuration - 5.0) < 0.01)
        #expect(plan.editedTime(forSource: 4.2) == nil)
        #expect(abs((plan.editedTime(forSource: 2.0) ?? -1) - 1.0) < 0.01)
        #expect(abs((plan.editedTime(forSource: 8.0) ?? -1) - 3.0) < 0.01)
        #expect(abs(plan.sourceTime(forEdited: 3.0) - 8.0) < 0.01)
    }

    @Test func remapsInteractionLogAndChaptersAcrossCuts() {
        var settings = EditSettings()
        settings.cutRanges = [CutRange(start: 2.0, end: 4.0)]
        let plan = KeptSegmentPlanner.plan(sourceDuration: 8.0, settings: settings)

        let log = InteractionLog(
            captureSize: CGSize(width: 1440, height: 900),
            duration: 8.0,
            events: [
                InteractionEvent(time: 1.0, x: 0.2, y: 0.3, kind: .leftClick,
                                 targetElement: UIElementInfo(role: "AXButton", title: "Save")),
                InteractionEvent(time: 3.0, x: 0.5, y: 0.5, kind: .leftClick), // inside cut
                InteractionEvent(time: 6.0, x: 0.8, y: 0.4, kind: .rightClick),
            ],
            keystrokes: [KeystrokeEvent(time: 5.5, duration: 1.0, label: "⌘S", isShortcut: true)],
            chapters: [
                ChapterMarker(time: 3.0, title: "Dropped"),
                ChapterMarker(time: 5.0, title: "Kept"),
            ]
        )

        let remapped = plan.remap(log: log)
        #expect(remapped.events.count == 2)
        #expect(remapped.events[0].targetElement?.displayLabel == "AXButton \"Save\"")
        #expect(abs(remapped.events[1].time - 4.0) < 0.01)
        #expect(remapped.chapters.count == 1)
        #expect(remapped.chapters[0].title == "Kept")
        #expect(abs(remapped.chapters[0].time - 3.0) < 0.01)
        #expect(remapped.keystrokes.count == 1)
        #expect(abs(remapped.keystrokes[0].time - 3.5) < 0.01)
    }

    @Test func detectsSilencesAndIdleSpeedups() {
        let words = [
            TranscriptWord(text: "Start", start: 0.2, end: 0.6),
            TranscriptWord(text: "later", start: 3.2, end: 3.7),
        ]
        let transcript = Transcript(locale: "en-US", duration: 6.0, words: words)

        let silences = AudioSilenceDetector.detectSilences(in: transcript, minimumSilence: 0.9, padding: 0.1)
        #expect(silences.count == 2) // 0.7..3.1 and 3.8..6.0
        #expect(silences[0].start < 0.8 && silences[0].end > 3.0)

        let speedups = SpeedPlanner.suggestIdleSpeedups(
            duration: 12.0,
            events: [InteractionEvent(time: 1.0, x: 0.5, y: 0.5, kind: .leftClick)],
            minimumIdleGap: 3.5
        )
        #expect(!speedups.isEmpty)
        #expect(speedups[0].rate > 1.0)
    }

    @Test func detectsSensitiveSecretsAndLeavesNormalCodeAlone() {
        let sample = """
        OPENAI_API_KEY=sk-proj-abc123def456ghi789jkl012
        TOKEN=ghp_1234567890abcdefghij123456
        aws=AKIAIOSFODNN7EXAMPLE
        user=dev@acme.io
        """
        let matches = SecretPatternDetector.matches(in: sample)
        let kinds = Set(matches.map(\.kind))
        #expect(kinds.contains(.apiKey))
        #expect(kinds.contains(.accessToken))
        #expect(kinds.contains(.awsCredential))
        #expect(kinds.contains(.email))

        #expect(SecretPatternDetector.matches(in: "let count = items.count + 1").isEmpty)
    }

    @Test func autoTitleAndSharePageWithChapters() {
        let log = InteractionLog(
            captureSize: CGSize(width: 1280, height: 720),
            duration: 20,
            events: [
                InteractionEvent(
                    time: 2, x: 0.5, y: 0.5, kind: .leftClick,
                    targetElement: UIElementInfo(role: "AXButton", title: "Deploy")
                ),
            ],
            contextTimeline: [
                ContextSample(time: 0, appName: "Xcode", windowTitle: "Velo.swift"),
                ContextSample(time: 9, appName: "Safari", windowTitle: "Dashboard", url: "https://example.com"),
            ],
            keystrokes: [KeystrokeEvent(time: 4, label: "⌘B", isShortcut: true)],
            chapters: [ChapterMarker(time: 1, title: "Intro")]
        )
        let title = RecordingTitleGenerator.suggestTitle(log: log, transcript: nil)
        #expect(title.contains("Xcode"))

        let chapters = RecordingTitleGenerator.buildChapters(log: log, transcript: nil)
        #expect(chapters.count >= 2)

        let rec = Recording(url: URL(fileURLWithPath: "/tmp/demo.mp4"), createdAt: Date(), fileSize: 1024)
        let prompt = AgentPromptBuilder.build(recording: rec, duration: 20, log: log, transcript: nil)
        #expect(prompt.contains("AXButton \"Deploy\""))
        #expect(prompt.contains("⌘B"))
        #expect(prompt.contains("## Chapters"))

        let html = SharePageBuilder.html(for: SharePageContext(
            title: title,
            mediaURL: URL(string: "https://cdn.example.com/demo.mp4")!,
            duration: 20,
            chapters: chapters
        ))
        #expect(html.contains("class=\"chapter\""))
        #expect(html.contains("Intro"))
    }

    @Test func legacyJSONDecodesWithoutNewKeys() throws {
        let oldOptionsJSON = Data(#"{"mode":"display","cameraEnabled":true,"frameRate":60}"#.utf8)
        let opts = try JSONDecoder().decode(RecordingOptions.self, from: oldOptionsJSON)
        #expect(opts.frameRate == 60)
        #expect(opts.showKeystrokes == false)
        #expect(opts.captureUIElements == true)

        let oldEditJSON = Data(#"{"zoomEnabled":true,"annotations":[]}"#.utf8)
        let edits = try JSONDecoder().decode(EditSettings.self, from: oldEditJSON)
        #expect(edits.aspectRatio == .original)
        #expect(edits.globalSpeed == 1.0)
        #expect(edits.cutRanges.isEmpty)
        #expect(edits.audio == AudioStyle())

        let oldLogJSON = Data(#"{"captureWidth":1440,"captureHeight":900,"duration":5,"events":[{"time":1,"x":0.5,"y":0.5,"kind":"leftClick"}]}"#.utf8)
        let log = try JSONDecoder().decode(InteractionLog.self, from: oldLogJSON)
        #expect(log.version == 1)
        #expect(log.keystrokes.isEmpty)
        #expect(log.chapters.isEmpty)
        #expect(log.events[0].targetElement == nil)
    }

    @Test func libraryIgnoresCameraSidecarVideos() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-lib-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let main = dir.appendingPathComponent("Clip.mp4")
        let cam = RecordingLibrary.cameraURL(for: main)
        try Data("video".utf8).write(to: main)
        try Data("cam".utf8).write(to: cam)

        let recs = try RecordingLibrary(directory: dir).recordings()
        #expect(recs.count == 1)
        #expect(recs[0].url.lastPathComponent == "Clip.mp4")
    }

    @Test func compositorRendersVerticalTiltKeystrokesAndCameraLayer() {
        let src = CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720))
        let cam = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))

        var plan = RenderPlan()
        plan.aspectRatio = .vertical9x16
        plan.outputSize = AspectRatioPreset.vertical9x16.outputSize(for: src.extent.size)
        plan.background.enabled = true
        plan.background.tilt3D = 0.8
        plan.keystrokes = [KeystrokeEvent(time: 0.5, duration: 1.0, label: "⌘K", isShortcut: true)]
        plan.hasSeparateCameraTrack = true
        plan.cameraLayer.layout = .cornerBubble

        let rendered = Compositor.render(src, at: 0.8, plan: plan, cameraImage: cam)
        #expect(abs(rendered.extent.width - (plan.outputSize?.width ?? 0)) < 2)
        #expect(abs(rendered.extent.height - (plan.outputSize?.height ?? 0)) < 2)
        #expect(rendered.extent.height > rendered.extent.width)
    }

    @Test func gifExporterProducesValidAnimatedGIF() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-gif-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let rawURL = dir.appendingPathComponent("raw.mov")
        let mp4URL = dir.appendingPathComponent("clip.mp4")
        let gifURL = dir.appendingPathComponent("clip.gif")

        let queue = DispatchQueue(label: "test.gif.capture")
        let writer = try CaptureWriter(
            configuration: .init(outputURL: rawURL, width: 320, height: 240, frameRate: 24, codec: .h264, audioSources: []),
            queue: queue
        )
        for i in 0..<30 {
            let pts = CMTime(seconds: 100.0 + Double(i) / 24.0, preferredTimescale: 600)
            queue.sync { writer.appendVideo(makeSolidBuffer(width: 320, height: 240, pts: pts)) }
            try await Task.sleep(for: .milliseconds(4))
        }
        _ = try await writer.finish(at: CMTime(seconds: 101.25, preferredTimescale: 600))
        try await MediaProcessor.finalize(capture: rawURL, to: mp4URL)

        var settings = EditSettings()
        settings.background.enabled = true
        settings.cursor.showKeystrokes = true
        let log = InteractionLog(
            captureSize: CGSize(width: 320, height: 240),
            duration: 1.0,
            events: [],
            keystrokes: [KeystrokeEvent(time: 0.1, duration: 0.8, label: "⌘C", isShortcut: true)]
        )

        try await GIFExporter.export(
            videoURL: mp4URL,
            settings: settings,
            log: log,
            configuration: .init(frameRate: 8, maxLongEdge: 320),
            to: gifURL
        )

        let source = CGImageSourceCreateWithURL(gifURL as CFURL, nil)
        #expect(source != nil)
        #expect((source.map(CGImageSourceGetCount) ?? 0) >= 4)
    }

    private func makeSolidBuffer(width: Int, height: Int, pts: CMTime) -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &pixelBuffer
        )
        let pb = pixelBuffer!
        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddress(pb) {
            memset(base, 0x40, CVPixelBufferGetBytesPerRow(pb) * height)
        }
        CVPixelBufferUnlockBaseAddress(pb, [])

        var desc: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &desc)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 24), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescription: desc!, sampleTiming: &timing, sampleBufferOut: &sample
        )
        return sample!
    }
}
