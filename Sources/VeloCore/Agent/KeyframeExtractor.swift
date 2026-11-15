import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Extracts representative JPEG keyframe screenshots from a recording for AI agents.
public enum KeyframeExtractor {
    public struct Request: Equatable, Sendable {
        public var maxKeyframes: Int
        public var minimumGapSeconds: Double
        public var maxDimension: CGFloat

        public init(maxKeyframes: Int = 8, minimumGapSeconds: Double = 1.5, maxDimension: CGFloat = 1440) {
            self.maxKeyframes = max(1, maxKeyframes)
            self.minimumGapSeconds = max(0.25, minimumGapSeconds)
            self.maxDimension = max(320, maxDimension)
        }
    }

    public static func keyframesDirectory(for videoURL: URL, library: RecordingLibrary) -> URL {
        let safeName = videoURL.deletingPathExtension().lastPathComponent
        return library.directory
            .appendingPathComponent(".keyframes", isDirectory: true)
            .appendingPathComponent(safeName, isDirectory: true)
    }

    /// Selects key moments (context switches + spaced clicks, falling back to even intervals)
    /// and writes JPEG frames into `outputDirectory`.
    public static func extract(
        from videoURL: URL,
        log: InteractionLog?,
        to outputDirectory: URL,
        request: Request = .init()
    ) async throws -> [AgentKeyframe] {
        let asset = AVURLAsset(url: videoURL)
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first else {
            return []
        }
        _ = videoTrack
        let durationTime = try await asset.load(.duration)
        let duration = durationTime.isNumeric ? durationTime.seconds : (log?.duration ?? 0)
        guard duration > 0 else { return [] }

        let candidates = selectCandidateMoments(duration: duration, log: log, request: request)
        guard !candidates.isEmpty else { return [] }

        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: request.maxDimension, height: request.maxDimension)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)

        var extracted: [AgentKeyframe] = []
        for (index, moment) in candidates.enumerated() {
            let cmTime = CMTime(seconds: min(max(moment.time, 0), max(0, duration - 0.05)), preferredTimescale: 600)
            guard let (cgImage, actualTime) = try? await generator.image(at: cmTime) else { continue }
            let fileName = String(format: "keyframe_%02d.jpg", index + 1)
            let fileURL = outputDirectory.appendingPathComponent(fileName)
            guard writeJPEG(cgImage, to: fileURL) else { continue }
            extracted.append(AgentKeyframe(
                time: actualTime.seconds.isFinite ? actualTime.seconds : moment.time,
                reason: moment.reason,
                imagePath: fileURL.path,
                clickX: moment.clickX,
                clickY: moment.clickY,
                appName: moment.appName,
                url: moment.url
            ))
        }
        return extracted
    }

    // MARK: - Moment Selection

    struct Moment {
        var time: Double
        var reason: String
        var clickX: Double?
        var clickY: Double?
        var appName: String?
        var url: String?
    }

    static func selectCandidateMoments(
        duration: Double,
        log: InteractionLog?,
        request: Request
    ) -> [Moment] {
        var chosen: [Moment] = []

        func canAdd(at time: Double) -> Bool {
            chosen.allSatisfy { abs($0.time - time) >= request.minimumGapSeconds }
        }

        if let log {
            // 1. Prioritize context switches (new app or URL).
            for ctx in log.contextTimeline where chosen.count < request.maxKeyframes {
                let t = min(max(ctx.time + 0.15, 0), duration)
                if canAdd(at: t) {
                    chosen.append(Moment(
                        time: t,
                        reason: "Opened \(ctx.appName)",
                        appName: ctx.appName,
                        url: ctx.url
                    ))
                }
            }

            // 2. Add click moments (slightly before/at the click so UI state is visible).
            for click in log.events where chosen.count < request.maxKeyframes {
                if canAdd(at: click.time) {
                    let ctx = AgentPromptBuilder.activeContext(at: click.time, in: log.contextTimeline)
                    let label = ctx.map { "Click in \($0.appName)" } ?? "Click"
                    chosen.append(Moment(
                        time: click.time,
                        reason: label,
                        clickX: click.x,
                        clickY: click.y,
                        appName: ctx?.appName,
                        url: ctx?.url
                    ))
                }
            }
        }

        // 3. Always ensure at least an opening / overview frame or evenly spaced checkpoints.
        if chosen.isEmpty {
            let count = min(request.maxKeyframes, max(1, Int((duration / max(request.minimumGapSeconds * 2, 3)).rounded())))
            for i in 0..<count {
                let t = count == 1 ? min(0.25, duration * 0.5) : duration * Double(i) / Double(count)
                let ctx = log.flatMap { AgentPromptBuilder.activeContext(at: t, in: $0.contextTimeline) }
                chosen.append(Moment(time: t, reason: "Frame checkpoint", appName: ctx?.appName, url: ctx?.url))
            }
        }

        return chosen.sorted { $0.time < $1.time }
    }

    private static func writeJPEG(_ image: CGImage, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return false }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.82]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }
}
