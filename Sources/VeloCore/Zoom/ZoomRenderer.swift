import AVFoundation
import CoreImage

/// Applies a `ZoomTimeline` to video, for live preview and for export.
public enum ZoomRenderer {
    public enum RenderError: LocalizedError {
        case cannotExport
        case failed(Error?)

        public var errorDescription: String? {
            switch self {
            case .cannotExport: "This video can't be exported with zoom."
            case .failed(let error): error?.localizedDescription ?? "Zoom export failed."
            }
        }
    }

    /// A video composition that crops and scales every frame. Assign it to an
    /// `AVPlayerItem` to preview, or to an export session to render.
    public static func videoComposition(for asset: AVAsset, timeline: ZoomTimeline) async throws -> AVVideoComposition {
        try await AVVideoComposition.videoComposition(with: asset) { request in
            let source = request.sourceImage
            let extent = source.extent
            let state = timeline.state(at: request.compositionTime.seconds)

            guard state.scale > 1.001 else {
                request.finish(with: source, context: nil)
                return
            }

            // visibleRect is top-left based; Core Image is bottom-left based.
            let visible = state.visibleRect(in: extent.size)
            let originY = extent.height - visible.maxY
            let s = CGFloat(state.scale)
            let transform = CGAffineTransform(translationX: -visible.minX - extent.minX, y: -originY - extent.minY)
                .concatenating(CGAffineTransform(scaleX: s, y: s))
                .concatenating(CGAffineTransform(translationX: extent.minX, y: extent.minY))

            let zoomed = source
                .clampedToExtent() // avoids soft/transparent edges from resampling
                .transformed(by: transform, highQualityDownsample: true)
                .cropped(to: extent)
            request.finish(with: zoomed, context: nil)
        }
    }

    /// Renders `input` with zoom applied into a new .mp4 at `output`.
    public static func export(_ input: URL, timeline: ZoomTimeline, to output: URL) async throws {
        let asset = AVURLAsset(url: input)
        let composition = try await videoComposition(for: asset, timeline: timeline)

        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw RenderError.cannotExport
        }
        session.videoComposition = composition
        session.shouldOptimizeForNetworkUse = true

        try? FileManager.default.removeItem(at: output)
        do {
            try await session.export(to: output, as: .mp4)
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw RenderError.failed(error)
        }
    }
}
