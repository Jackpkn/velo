import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import VeloCore

@Suite("Edited export", .serialized)
struct EditedExportTests {
    @Test func trimsAndFramesInOnePass() async throws {
        let renderer = ZoomRendererTests()
        let source = try await renderer.makeSplitClip()
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("velo-edit-\(UUID().uuidString).mp4")
        defer { [source, output].forEach { try? FileManager.default.removeItem(at: $0) } }

        var plan = RenderPlan()
        plan.background.enabled = true
        plan.background.presetID = "black"
        plan.background.padding = 0.15
        plan.background.shadow = false
        plan.clicks = [InteractionEvent(time: 1.0, x: 0.5, y: 0.5, kind: .leftClick)]
        plan.captureWidthPoints = 320

        let range = CMTimeRange(start: renderer.time(0.5), end: renderer.time(1.5))
        let progress = ProgressRecorder()
        try await RenderPipeline.export(source, plan: plan, timeRange: range, to: output) { progress.record($0) }

        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 1.0) < 0.1, "got \(duration)")
        #expect(progress.last == 1)

        // Padding shows the black backdrop; the centre still shows the (white-topped) video.
        #expect(try await renderer.luma(of: output, at: 0.2, x: 0.03, y: 0.03) < 40)
        #expect(try await renderer.luma(of: output, at: 0.2, x: 0.5, y: 0.3) > 190)
    }
}

/// Thread-safe sink for progress callbacks.
final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []

    func record(_ value: Double) {
        lock.lock(); defer { lock.unlock() }
        values.append(value)
    }

    var last: Double? {
        lock.lock(); defer { lock.unlock() }
        return values.last
    }
}
