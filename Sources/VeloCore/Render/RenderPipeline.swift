import AVFoundation
import CoreImage

/// Applies a `RenderPlan` to video, for live preview and for export.
public enum RenderPipeline {
    public enum RenderError: LocalizedError {
        case cannotExport
        case failed(Error?)

        public var errorDescription: String? {
            switch self {
            case .cannotExport: "This video can't be exported with these edits."
            case .failed(let error): error?.localizedDescription ?? "Export failed."
            }
        }
    }

    private static let previewContext = CIContext(options: [.cacheIntermediates: true])

    /// A video composition that renders every frame through the `Compositor`.
    /// Assign it to an `AVPlayerItem` to preview, or to an export session to render.
    public static func videoComposition(for asset: AVAsset, plan: RenderPlan) async throws -> AVVideoComposition {
        let context = previewContext
        return try await AVVideoComposition.videoComposition(with: asset) { request in
            let frame = Compositor.render(request.sourceImage, at: request.compositionTime.seconds, plan: plan)
            request.finish(with: frame, context: context)
        }
    }

    /// Renders `input` (optionally limited to `timeRange`) with the plan applied into a new .mp4.
    ///
    /// Times inside the plan are in the *source* timeline, so trimming via
    /// `timeRange` needs no re-basing of zooms, clicks or captions.
    public static func export(
        _ input: URL,
        plan: RenderPlan,
        timeRange: CMTimeRange? = nil,
        to output: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let asset = AVURLAsset(url: input)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw RenderError.cannotExport
        }
        if !plan.isIdentity {
            session.videoComposition = try await videoComposition(for: asset, plan: plan)
        }
        if let timeRange { session.timeRange = timeRange }
        session.shouldOptimizeForNetworkUse = true

        try? FileManager.default.removeItem(at: output)

        let monitor = Task {
            guard let progress else { return }
            for await state in session.states(updateInterval: 0.2) {
                if case .exporting(let p) = state { progress(p.fractionCompleted) }
            }
        }
        defer { monitor.cancel() }

        do {
            try await session.export(to: output, as: .mp4)
            progress?(1)
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw RenderError.failed(error)
        }
    }
}
