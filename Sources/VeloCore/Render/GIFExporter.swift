import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Exports an edited recording (including zoom, backdrop, keystrokes, annotations,
/// cuts, speed ramps, and aspect ratio) as a looping animated GIF using native `ImageIO`.
public enum GIFExporter {
    public struct Configuration: Equatable, Sendable {
        public var frameRate: Int
        public var maxLongEdge: Int
        public var loopCount: Int

        public init(frameRate: Int = 12, maxLongEdge: Int = 960, loopCount: Int = 0) {
            self.frameRate = min(max(frameRate, 4), 24)
            self.maxLongEdge = min(max(maxLongEdge, 320), 1600)
            self.loopCount = max(0, loopCount)
        }
    }

    /// Renders frames directly from `videoURL` using the active `EditTimelinePlan` and `RenderPlan` into `destinationURL`.
    public static func export(
        videoURL: URL,
        settings: EditSettings,
        log: InteractionLog?,
        transcript: Transcript? = nil,
        configuration: Configuration = Configuration(),
        to destinationURL: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let asset = AVURLAsset(url: videoURL)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaProcessor.ProcessingError.noMedia
        }

        let naturalSize = try await track.load(.naturalSize).applying(try await track.load(.preferredTransform))
        let absNatural = CGSize(width: abs(naturalSize.width), height: abs(naturalSize.height))
        let sourceDuration = try await asset.load(.duration).seconds
        guard sourceDuration > 0, absNatural.width > 0, absNatural.height > 0 else {
            throw MediaProcessor.ProcessingError.noMedia
        }

        let timelinePlan = KeptSegmentPlanner.plan(sourceDuration: sourceDuration, settings: settings)
        let editedDuration = timelinePlan.totalEditedDuration
        guard editedDuration > 0.05 else { throw MediaProcessor.ProcessingError.noMedia }

        let targetAspectSize = settings.aspectRatio.outputSize(for: absNatural)
        let scaleFactor = min(1.0, Double(configuration.maxLongEdge) / max(targetAspectSize.width, targetAspectSize.height))
        let renderSize = CGSize(
            width: Double(VideoEncodingProfile.evenPixels(targetAspectSize.width * scaleFactor)),
            height: Double(VideoEncodingProfile.evenPixels(targetAspectSize.height * scaleFactor))
        )

        let remappedLog = log.map { timelinePlan.remap(log: $0) }
        let remappedCaptions: [CaptionOverlay]
        if settings.captions.burnIn, let transcript {
            let rawCues = CaptionBuilder().cues(for: transcript)
            let cues = timelinePlan.remap(captions: rawCues)
            let captionStyle = settings.captions
            remappedCaptions = cues.compactMap { cue in
                CaptionRenderer.image(lines: cue.lines, frameSize: renderSize, style: captionStyle)
                    .map { CaptionOverlay(start: cue.start, end: cue.end, image: $0) }
            }
        } else {
            remappedCaptions = []
        }

        let resolvedSegments: [ZoomSegment]
        if let existing = settings.zoomSegments {
            resolvedSegments = timelinePlan.remap(zoomSegments: existing)
        } else if let remappedLog {
            resolvedSegments = ZoomPlanner.plan(
                events: remappedLog.events,
                duration: editedDuration,
                settings: settings.zoom
            )
        } else {
            resolvedSegments = []
        }

        var renderPlan = RenderPlan()
        if settings.zoomEnabled, !resolvedSegments.isEmpty {
            renderPlan.zoom = ZoomTimeline(settings: settings.zoom, segments: resolvedSegments)
        }
        renderPlan.background = settings.background
        if let customPath = settings.background.customImagePath {
            renderPlan.customBackdropImage = CIImage(contentsOf: URL(fileURLWithPath: customPath))
        }
        if settings.cursor.renderCursor, let samples = remappedLog?.cursor, !samples.isEmpty {
            renderPlan.cursorTrack = CursorTrack(samples: samples, smoothing: settings.cursor.smoothing)
            renderPlan.cursorScale = settings.cursor.size
        }
        renderPlan.cursorMotionBlur = settings.cursor.motionBlur
        if settings.cursor.highlightClicks {
            renderPlan.clicks = remappedLog?.events ?? []
        }
        if settings.cursor.showKeystrokes {
            renderPlan.keystrokes = remappedLog?.keystrokes ?? []
        }
        renderPlan.captions = remappedCaptions
        renderPlan.annotations = timelinePlan.remap(annotations: settings.annotations)
        renderPlan.aspectRatio = settings.aspectRatio
        renderPlan.outputSize = renderSize
        renderPlan.cameraLayer = settings.cameraLayer
        renderPlan.captureWidthPoints = remappedLog?.captureWidth ?? 0

        let cameraURL = RecordingLibrary.cameraURL(for: videoURL)
        let cameraGenerator: AVAssetImageGenerator?
        if settings.cameraLayer.layout != .hidden, FileManager.default.fileExists(atPath: cameraURL.path) {
            let camAsset = AVURLAsset(url: cameraURL)
            let gen = AVAssetImageGenerator(asset: camAsset)
            gen.appliesPreferredTrackTransform = true
            gen.requestedTimeToleranceBefore = CMTime(seconds: 0.06, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: 0.06, preferredTimescale: 600)
            gen.maximumSize = CGSize(width: 720, height: 720)
            renderPlan.hasSeparateCameraTrack = true
            cameraGenerator = gen
        } else {
            cameraGenerator = nil
        }

        let totalFrames = max(2, Int((editedDuration * Double(configuration.frameRate)).rounded()))
        let frameDelay = 1.0 / Double(configuration.frameRate)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.maximumSize = absNatural

        try? FileManager.default.removeItem(at: destinationURL)
        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.gif.identifier as CFString,
            totalFrames,
            nil
        ) else {
            throw MediaProcessor.ProcessingError.cannotAdd
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: configuration.loopCount],
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        let frameProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: frameDelay],
        ]

        let ciContext = RenderPipeline.previewContext
        for frameIndex in 0..<totalFrames {
            try Task.checkCancellation()
            let editedTime = Double(frameIndex) * frameDelay
            let sourceTime = timelinePlan.sourceTime(forEdited: editedTime)
            let (cgImage, _) = try await generator.image(at: CMTime(seconds: sourceTime, preferredTimescale: 600))
            let rawCI = CIImage(cgImage: cgImage)
            let camCI: CIImage?
            if let cameraGenerator,
               let camPair = try? await cameraGenerator.image(at: CMTime(seconds: sourceTime, preferredTimescale: 600)) {
                camCI = CIImage(cgImage: camPair.image)
            } else {
                camCI = nil
            }
            let composited = Compositor.render(
                rawCI,
                at: editedTime,
                plan: renderPlan,
                cameraImage: camCI
            )
            let outputRect = CGRect(origin: .zero, size: renderSize)
            if let finalCG = ciContext.createCGImage(composited, from: outputRect) {
                CGImageDestinationAddImage(destination, finalCG, frameProperties as CFDictionary)
            }
            progress?(Double(frameIndex + 1) / Double(totalFrames))
        }

        guard CGImageDestinationFinalize(destination) else {
            throw MediaProcessor.ProcessingError.cannotAdd
        }
    }
}
