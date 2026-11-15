import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import VeloCore

@Suite("Zoom planning")
struct ZoomTimelineTests {
    private func click(_ time: Double, _ x: Double = 0.5, _ y: Double = 0.5) -> InteractionEvent {
        InteractionEvent(time: time, x: x, y: y, kind: .leftClick)
    }

    private var settings: ZoomSettings {
        var s = ZoomSettings()
        s.scale = 2; s.transition = 0.5; s.hold = 1; s.mergeGap = 2; s.pan = 0.4
        return s
    }

    @Test func noClicksMeansNoZoom() {
        let timeline = ZoomTimeline(settings: settings, segments: ZoomPlanner.plan(events: [], duration: 10, settings: settings))
        #expect(timeline.isEmpty)
        #expect(timeline.state(at: 3) == .identity)
    }

    @Test func singleClickZoomsInAndOut() throws {
        let segments = ZoomPlanner.plan(events: [click(5, 0.2, 0.3)], duration: 20, settings: settings)
        let segment = try #require(segments.first)
        #expect(segments.count == 1)
        #expect(segment.zoomInStart == 4.5)
        #expect(segment.zoomInEnd == 5)
        #expect(segment.zoomOutStart == 6)
        #expect(segment.zoomOutEnd == 6.5)

        let timeline = ZoomTimeline(settings: settings, segments: segments)
        #expect(timeline.state(at: 4).scale == 1)
        #expect(timeline.state(at: 4.75).scale > 1 && timeline.state(at: 4.75).scale < 2)
        #expect(timeline.state(at: 5) == ZoomState(scale: 2, focusX: 0.2, focusY: 0.3))
        #expect(timeline.state(at: 5.9).scale == 2)
        #expect(timeline.state(at: 7).scale == 1)
    }

    @Test func burstsMergeAndPan() throws {
        let events = [click(2, 0.1, 0.1), click(3, 0.9, 0.9)]
        let segments = ZoomPlanner.plan(events: events, duration: 20, settings: settings)
        #expect(segments.count == 1)
        let timeline = ZoomTimeline(settings: settings, segments: segments)

        // Holds on the first click until the pan starts, then arrives exactly on time.
        #expect(timeline.state(at: 2.5).focusX == 0.1)
        let mid = timeline.state(at: 2.8)
        #expect(mid.focusX > 0.1 && mid.focusX < 0.9)
        #expect(mid.scale == 2)
        #expect(timeline.state(at: 3).focusX == 0.9)
    }

    @Test func separateBurstsStaySeparate() {
        let segments = ZoomPlanner.plan(events: [click(1), click(10)], duration: 20, settings: settings)
        #expect(segments.count == 2)
    }

    @Test func overlappingTransitionsMerge() {
        // Clicks further apart than mergeGap, but whose zoom-out (1.5–2.0) would
        // overlap the next zoom-in, become one segment instead of a jittery out-and-in.
        var s = settings
        s.mergeGap = 1
        let separate = ZoomPlanner.plan(events: [click(0.5), click(3.4)], duration: 20, settings: s) // in at 2.9
        let merged = ZoomPlanner.plan(events: [click(0.5), click(2.4)], duration: 20, settings: s)   // in at 1.9
        #expect(separate.count == 2)
        #expect(merged.count == 1)
    }

    @Test func clampsToClipBounds() throws {
        let segments = ZoomPlanner.plan(events: [click(0.1), click(9.9)], duration: 10, settings: settings)
        #expect(segments.first?.zoomInStart == 0)
        #expect(segments.last?.zoomOutEnd == 10)
    }

    @Test func visibleRectStaysInsideFrame() {
        let size = CGSize(width: 1000, height: 500)
        #expect(ZoomState.identity.visibleRect(in: size) == CGRect(origin: .zero, size: size))
        #expect(ZoomState(scale: 2, focusX: 0.5, focusY: 0.5).visibleRect(in: size) == CGRect(x: 250, y: 125, width: 500, height: 250))
        // Focus in a corner: rect is pushed back inside instead of showing black.
        #expect(ZoomState(scale: 2, focusX: 0, focusY: 1).visibleRect(in: size) == CGRect(x: 0, y: 250, width: 500, height: 250))
    }

    @Test func easingIsMonotonicAndBounded() {
        var previous = -1.0
        for step in 0...20 {
            let value = easeInOut(Double(step) / 20)
            #expect(value >= previous)
            previous = value
        }
        #expect(easeInOut(0) == 0)
        #expect(easeInOut(1) == 1)
    }
}

@Suite("Zoom rendering", .serialized)
struct ZoomRendererTests {
    func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }

    /// 2s clip whose top half is white and bottom half is black.
    func makeSplitClip() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("velo-split-\(UUID().uuidString).mov")
        let queue = DispatchQueue(label: "test.split")
        let writer = try CaptureWriter(
            configuration: .init(outputURL: url, width: 320, height: 240, frameRate: 30, codec: .h264, audioSources: []),
            queue: queue
        )
        for frame in 0..<60 {
            queue.sync { writer.appendVideo(Synth.splitVideo(pts: time(100 + Double(frame) / 30))) }
            try await Task.sleep(for: .milliseconds(2))
        }
        _ = try await writer.finish(at: time(102))
        return url
    }

    func luma(of url: URL, at seconds: Double, x: Double, y: Double) async throws -> Int {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (image, _) = try await generator.image(at: time(seconds))

        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Bitmap memory rows run top to bottom.
        let px = Int(Double(width) * x), py = Int(Double(height) * y)
        return Int(pixels[(py * width + px) * 4])
    }

    @Test func zoomsTowardTheClickedRegion() async throws {
        let source = try await makeSplitClip()
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("velo-zoom-\(UUID().uuidString).mp4")
        defer { [source, output].forEach { try? FileManager.default.removeItem(at: $0) } }

        // Click near the top: zooming 2.5× there should fill the frame with the white top half.
        let log = InteractionLog(
            captureSize: CGSize(width: 320, height: 240),
            duration: 2,
            events: [InteractionEvent(time: 1.0, x: 0.5, y: 0.1, kind: .leftClick)]
        )
        var settings = ZoomSettings(scale: 2.5)
        settings.transition = 0.5
        let timeline = ZoomTimeline(log: log, settings: settings)

        var plan = RenderPlan()
        plan.zoom = timeline
        try await RenderPipeline.export(source, plan: plan, to: output)

        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 2) < 0.1)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 320, height: 240))

        // A point 70% down the frame is black in the source…
        #expect(try await luma(of: source, at: 1.0, x: 0.5, y: 0.7) < 60)
        // …but white once zoomed into the top region.
        #expect(try await luma(of: output, at: 1.0, x: 0.5, y: 0.7) > 190)
        // Before the zoom starts the output matches the source.
        #expect(try await luma(of: output, at: 0.1, x: 0.5, y: 0.7) < 60)
    }
}

extension Synth {
    /// Frame with a white top half and black bottom half.
    static func splitVideo(pts: CMTime) -> CMSampleBuffer {
        let sample = video(pts: pts)
        let buffer = CMSampleBufferGetImageBuffer(sample)!
        CVPixelBufferLockBaseAddress(buffer, [])
        let lumaBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
        let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let rows = CVPixelBufferGetHeightOfPlane(buffer, 0)
        for row in 0..<rows {
            memset(lumaBase + row * rowBytes, row < rows / 2 ? 235 : 16, rowBytes)
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return sample
    }
}
