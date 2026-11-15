import AVFoundation
import CoreImage
import CoreMedia
import Foundation

/// Prepared composition ready for playback in `AVPlayerItem` or offline export.
public struct PreparedComposition: @unchecked Sendable {
    public let asset: AVAsset
    public let timelinePlan: EditTimelinePlan
    public let mainTrackID: CMPersistentTrackID?
    public let cameraTrackID: CMPersistentTrackID?
    public let audioMix: AVAudioMix?
    public let renderSize: CGSize
}

/// Applies a `RenderPlan` and non-destructive timeline edits (multi-cuts, speed ramps,
/// aspect ratio reframing, separate camera track compositing, and audio enhancements).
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

    public static let previewContext = CIContext(options: [.cacheIntermediates: true])

    /// Builds an `AVMutableComposition` reflecting trims, cuts, speed ramps, synced
    /// optional `<name>.cam.mp4`, and optional system-audio auto-ducking.
    public static func prepareComposition(
        for videoURL: URL,
        settings: EditSettings,
        preferredCameraURL: URL? = nil
    ) async throws -> PreparedComposition {
        let sourceAsset = AVURLAsset(url: videoURL)
        let sourceDuration = try await sourceAsset.load(.duration).seconds
        let videoTracks = try await sourceAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await sourceAsset.loadTracks(withMediaType: .audio)

        let naturalSize: CGSize
        let preferredTransform: CGAffineTransform
        if let vTrack = videoTracks.first {
            let rawSize = try await vTrack.load(.naturalSize)
            preferredTransform = try await vTrack.load(.preferredTransform)
            let rect = CGRect(origin: .zero, size: rawSize).applying(preferredTransform)
            naturalSize = CGSize(width: abs(rect.width), height: abs(rect.height))
        } else {
            preferredTransform = .identity
            naturalSize = .zero
        }
        let targetRenderSize = settings.aspectRatio.outputSize(for: naturalSize)
        let timelinePlan = KeptSegmentPlanner.plan(sourceDuration: sourceDuration, settings: settings)

        let camURL = preferredCameraURL ?? RecordingLibrary.cameraURL(for: videoURL)
        let hasCamFile = settings.cameraLayer.layout != .hidden
            && FileManager.default.fileExists(atPath: camURL.path)

        let needsCustomComposition = !timelinePlan.isIdentity(forSourceDuration: sourceDuration)
            || hasCamFile
            || (settings.audio.autoDuckSystemAudio && audioTracks.count >= 2)

        guard needsCustomComposition else {
            return PreparedComposition(
                asset: sourceAsset,
                timelinePlan: timelinePlan,
                mainTrackID: videoTracks.first?.trackID,
                cameraTrackID: nil,
                audioMix: nil,
                renderSize: targetRenderSize
            )
        }

        let composition = AVMutableComposition()
        var insertedMainTrackID: CMPersistentTrackID?
        var insertedCamTrackID: CMPersistentTrackID?

        let compVideoTrack = videoTracks.isEmpty ? nil : composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )
        if let compVideoTrack {
            compVideoTrack.preferredTransform = preferredTransform
            insertedMainTrackID = compVideoTrack.trackID
        }

        var compAudioTracks: [AVMutableCompositionTrack] = []
        for _ in audioTracks {
            if let t = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                compAudioTracks.append(t)
            }
        }

        let camAsset = hasCamFile ? AVURLAsset(url: camURL) : nil
        let camSourceTrack = try? await camAsset?.loadTracks(withMediaType: .video).first
        let camDuration = (try? await camAsset?.load(.duration).seconds) ?? 0
        let compCamTrack: AVMutableCompositionTrack?
        if let camSourceTrack {
            compCamTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            )
            compCamTrack?.preferredTransform = (try? await camSourceTrack.load(.preferredTransform)) ?? .identity
            insertedCamTrackID = compCamTrack?.trackID
        } else {
            compCamTrack = nil
        }

        var insertionPoint = CMTime.zero
        for segment in timelinePlan.segments {
            let start = CMTime(seconds: segment.sourceStart, preferredTimescale: 600)
            let dur = CMTime(seconds: segment.sourceDuration, preferredTimescale: 600)
            let range = CMTimeRange(start: start, duration: dur)
            let scaledDur = CMTime(seconds: segment.editedDuration, preferredTimescale: 600)

            if let compVideoTrack, let srcV = videoTracks.first {
                try? compVideoTrack.insertTimeRange(range, of: srcV, at: insertionPoint)
                if abs(segment.rate - 1.0) > 0.001 {
                    compVideoTrack.scaleTimeRange(CMTimeRange(start: insertionPoint, duration: dur), toDuration: scaledDur)
                }
            }
            for (idx, srcA) in audioTracks.enumerated() where idx < compAudioTracks.count {
                try? compAudioTracks[idx].insertTimeRange(range, of: srcA, at: insertionPoint)
                if abs(segment.rate - 1.0) > 0.001 {
                    compAudioTracks[idx].scaleTimeRange(CMTimeRange(start: insertionPoint, duration: dur), toDuration: scaledDur)
                }
            }
            if let compCamTrack, let camSourceTrack, segment.sourceStart < camDuration {
                let clampedDur = CMTime(
                    seconds: max(0.02, min(segment.sourceDuration, camDuration - segment.sourceStart)),
                    preferredTimescale: 600
                )
                let camRange = CMTimeRange(start: start, duration: clampedDur)
                try? compCamTrack.insertTimeRange(camRange, of: camSourceTrack, at: insertionPoint)
                if abs(segment.rate - 1.0) > 0.001 {
                    compCamTrack.scaleTimeRange(
                        CMTimeRange(start: insertionPoint, duration: clampedDur),
                        toDuration: scaledDur
                    )
                }
            }
            insertionPoint = CMTimeAdd(insertionPoint, scaledDur)
        }

        let audioMix: AVAudioMix?
        if settings.audio.autoDuckSystemAudio, compAudioTracks.count >= 2 {
            audioMix = await AudioEnhancer.makeAutoDuckAudioMix(
                voiceTrack: compAudioTracks[1],
                secondaryTracks: [compAudioTracks[0]]
            )
        } else {
            audioMix = nil
        }

        return PreparedComposition(
            asset: composition,
            timelinePlan: timelinePlan,
            mainTrackID: insertedMainTrackID,
            cameraTrackID: insertedCamTrackID,
            audioMix: audioMix,
            renderSize: targetRenderSize
        )
    }

    /// A video composition that renders every frame through the `Compositor`.
    public static func videoComposition(
        for asset: AVAsset,
        plan: RenderPlan,
        mainTrackID: CMPersistentTrackID? = nil,
        cameraTrackID: CMPersistentTrackID? = nil
    ) async throws -> AVVideoComposition {
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let primaryTrack = videoTracks.first else {
            throw RenderError.cannotExport
        }
        let rawSize = try await primaryTrack.load(.naturalSize)
        let transform = try await primaryTrack.load(.preferredTransform)
        let oriented = CGRect(origin: .zero, size: rawSize).applying(transform)
        let sourceSize = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        let resolvedRenderSize = plan.outputSize
            ?? (plan.aspectRatio != .original ? plan.aspectRatio.outputSize(for: sourceSize) : sourceSize)

        let needsCustomCompositor = cameraTrackID != nil
            || abs(resolvedRenderSize.width - sourceSize.width) > 1.5
            || abs(resolvedRenderSize.height - sourceSize.height) > 1.5

        if !needsCustomCompositor {
            let context = previewContext
            return try await AVVideoComposition.videoComposition(with: asset) { request in
                let frame = Compositor.render(request.sourceImage, at: request.compositionTime.seconds, plan: plan)
                request.finish(with: frame, context: context)
            }
        }

        let resolvedMainID = mainTrackID ?? primaryTrack.trackID
        let duration = try await asset.load(.duration)
        let nominalFPS = max(24, Int((try await primaryTrack.load(.nominalFrameRate)).rounded()))

        let instruction = VeloVideoCompositionInstruction(
            timeRange: CMTimeRange(start: .zero, duration: duration),
            plan: plan,
            mainTrackID: resolvedMainID,
            cameraTrackID: cameraTrackID
        )
        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = VeloVideoCompositor.self
        vc.renderSize = resolvedRenderSize
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(nominalFPS))
        vc.instructions = [instruction]
        return vc
    }

    /// Simple export helper preserving the existing single-URL API.
    public static func export(
        _ input: URL,
        plan: RenderPlan,
        timeRange: CMTimeRange? = nil,
        to output: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let asset = AVURLAsset(url: input)
        try await exportPrepared(
            asset: asset,
            plan: plan,
            mainTrackID: nil,
            cameraTrackID: nil,
            audioMix: nil,
            audioStyle: AudioStyle(),
            timeRange: timeRange,
            to: output,
            progress: progress
        )
    }

    /// Full non-destructive pipeline: cuts + speed segments + aspect ratio + camera layer + audio polish.
    public static func exportEdited(
        _ input: URL,
        settings: EditSettings,
        plan: RenderPlan,
        to output: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let prepared = try await prepareComposition(for: input, settings: settings)
        try await exportPrepared(
            asset: prepared.asset,
            plan: plan,
            mainTrackID: prepared.mainTrackID,
            cameraTrackID: prepared.cameraTrackID,
            audioMix: prepared.audioMix,
            audioStyle: settings.audio,
            timeRange: nil,
            to: output,
            progress: progress
        )
    }

    private static func exportPrepared(
        asset: AVAsset,
        plan: RenderPlan,
        mainTrackID: CMPersistentTrackID?,
        cameraTrackID: CMPersistentTrackID?,
        audioMix: AVAudioMix?,
        audioStyle: AudioStyle,
        timeRange: CMTimeRange?,
        to output: URL,
        progress: (@Sendable (Double) -> Void)?
    ) async throws {
        let needsAudioPolish = audioStyle.voiceIsolation || audioStyle.loudnessNormalize
        let renderTarget: URL
        if needsAudioPolish {
            renderTarget = output.deletingLastPathComponent()
                .appendingPathComponent(".velo-raw-\(UUID().uuidString).mp4")
        } else {
            renderTarget = output
        }

        let exportSessionAsset = asset
        guard let session = AVAssetExportSession(asset: exportSessionAsset, presetName: AVAssetExportPresetHighestQuality) else {
            throw RenderError.cannotExport
        }
        if !plan.isIdentity || cameraTrackID != nil {
            session.videoComposition = try await videoComposition(
                for: exportSessionAsset,
                plan: plan,
                mainTrackID: mainTrackID,
                cameraTrackID: cameraTrackID
            )
        }
        if let audioMix {
            session.audioMix = audioMix
        }
        if let timeRange { session.timeRange = timeRange }
        session.shouldOptimizeForNetworkUse = true

        try? FileManager.default.removeItem(at: renderTarget)

        let monitor = Task {
            guard let progress else { return }
            let weight = needsAudioPolish ? 0.85 : 1.0
            for await state in session.states(updateInterval: 0.2) {
                if case .exporting(let p) = state { progress(p.fractionCompleted * weight) }
            }
        }
        defer { monitor.cancel() }

        do {
            try await session.export(to: renderTarget, as: .mp4)
            if needsAudioPolish {
                try await AudioEnhancer.processVideoPreservingTrack(
                    input: renderTarget,
                    style: audioStyle,
                    to: output
                )
                try? FileManager.default.removeItem(at: renderTarget)
            }
            progress?(1)
        } catch {
            try? FileManager.default.removeItem(at: renderTarget)
            if needsAudioPolish { try? FileManager.default.removeItem(at: output) }
            throw RenderError.failed(error)
        }
    }
}

// MARK: - Multi-Track Custom AVVideoCompositing

private final class VeloVideoCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    var timeRange: CMTimeRange
    var enablePostProcessing: Bool = false
    var containsTweening: Bool = true
    var requiredSourceTrackIDs: [NSValue]?
    var passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid

    let plan: RenderPlan
    let mainTrackID: CMPersistentTrackID
    let cameraTrackID: CMPersistentTrackID?

    init(
        timeRange: CMTimeRange,
        plan: RenderPlan,
        mainTrackID: CMPersistentTrackID,
        cameraTrackID: CMPersistentTrackID?
    ) {
        self.timeRange = timeRange
        self.plan = plan
        self.mainTrackID = mainTrackID
        self.cameraTrackID = cameraTrackID
        var ids: [NSValue] = [NSNumber(value: mainTrackID)]
        if let cameraTrackID {
            ids.append(NSNumber(value: cameraTrackID))
        }
        self.requiredSourceTrackIDs = ids
    }
}

final class VeloVideoCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let renderQueue = DispatchQueue(label: "app.velo.compositor", qos: .userInitiated)
    private var renderContext = AVVideoCompositionRenderContext()

    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ]

    override init() {
        super.init()
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        renderQueue.sync {
            renderContext = newRenderContext
        }
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        renderQueue.async { [weak self] in
            guard let self else {
                request.finishCancelledRequest()
                return
            }
            guard let instruction = request.videoCompositionInstruction as? VeloVideoCompositionInstruction else {
                request.finish(with: RenderPipeline.RenderError.cannotExport)
                return
            }
            guard let mainBuffer = request.sourceFrame(byTrackID: instruction.mainTrackID) else {
                request.finish(with: RenderPipeline.RenderError.cannotExport)
                return
            }
            guard let outBuffer = self.renderContext.newPixelBuffer() else {
                request.finish(with: RenderPipeline.RenderError.cannotExport)
                return
            }

            let mainCI = CIImage(cvPixelBuffer: mainBuffer)
            let camCI: CIImage?
            if let camID = instruction.cameraTrackID,
               let camBuf = request.sourceFrame(byTrackID: camID) {
                camCI = CIImage(cvPixelBuffer: camBuf)
            } else {
                camCI = nil
            }

            let outSize = self.renderContext.size
            var plan = instruction.plan
            plan.outputSize = outSize
            let rendered = Compositor.render(
                mainCI,
                at: request.compositionTime.seconds,
                plan: plan,
                cameraImage: camCI
            )

            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            RenderPipeline.previewContext.render(
                rendered,
                to: outBuffer,
                bounds: CGRect(origin: .zero, size: outSize),
                colorSpace: colorSpace
            )
            request.finish(withComposedVideoFrame: outBuffer)
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        renderQueue.sync {}
    }
}
