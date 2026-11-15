import AVFoundation
import CoreGraphics
import Foundation
import VeloCore
import Vision

/// Scans sampled frames with on-device Vision OCR and generates timed blur
/// overlays for detected API keys, tokens, credentials, and emails.
enum PIIScanService {
    struct ScanResult: Sendable {
        var overlays: [AnnotationOverlay]
        var detectedKinds: [SecretMatch.Kind: Int]
    }

    static func scanForSecrets(
        in videoURL: URL,
        maxSamples: Int = 36,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> ScanResult {
        let asset = AVURLAsset(url: videoURL)
        let duration = try await asset.load(.duration).seconds
        guard duration > 0 else { return ScanResult(overlays: [], detectedKinds: [:]) }

        let count = min(maxSamples, max(2, Int(duration.rounded(.up))))
        let step = duration / Double(count)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1920, height: 1920)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)

        struct RawHit {
            var time: Double
            var rect: CGRect
            var kind: SecretMatch.Kind
        }

        var hits: [RawHit] = []
        var counts: [SecretMatch.Kind: Int] = [:]

        for idx in 0..<count {
            try Task.checkCancellation()
            let t = min(max(0, Double(idx) * step), max(0, duration - 0.05))
            if let pair = try? await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)) {
                let observations = recognizeText(in: pair.image)
                for obs in observations {
                    guard let top = obs.topCandidates(1).first else { continue }
                    let matches = SecretPatternDetector.matches(in: top.string)
                    guard let firstMatch = matches.first else { continue }

                    // Vision normalized coords: origin bottom-left -> Velo top-left.
                    let box = obs.boundingBox
                    let x = max(0, Double(box.minX) - 0.008)
                    let y = max(0, Double(1 - box.maxY) - 0.006)
                    let w = min(1 - x, Double(box.width) + 0.016)
                    let h = min(1 - y, Double(box.height) + 0.012)
                    let rect = CGRect(x: x, y: y, width: w, height: h)
                    hits.append(RawHit(time: t, rect: rect, kind: firstMatch.kind))
                    counts[firstMatch.kind, default: 0] += 1
                }
            }
            progress?(Double(idx + 1) / Double(count))
        }

        // Coalesce consecutive hits with overlapping bounding boxes into continuous timed blurs.
        var merged: [(start: Double, end: Double, rect: CGRect)] = []
        for hit in hits.sorted(by: { $0.time < $1.time }) {
            let spanEnd = min(duration, hit.time + max(step, 0.8))
            if let i = merged.lastIndex(where: {
                hit.time <= $0.end + 0.5 && rectanglesClose($0.rect, hit.rect)
            }) {
                merged[i].end = max(merged[i].end, spanEnd)
                merged[i].rect = merged[i].rect.union(hit.rect)
            } else {
                merged.append((max(0, hit.time - 0.15), spanEnd, hit.rect))
            }
        }

        let overlays = merged.map { item in
            AnnotationOverlay(
                kind: .blur,
                start: item.start,
                end: item.end,
                x: Double(item.rect.minX),
                y: Double(item.rect.minY),
                width: Double(item.rect.width),
                height: Double(item.rect.height)
            )
        }
        return ScanResult(overlays: overlays, detectedKinds: counts)
    }

    private static func recognizeText(in image: CGImage) -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([request])
        return request.results ?? []
    }

    private static func rectanglesClose(_ a: CGRect, _ b: CGRect) -> Bool {
        a.insetBy(dx: -0.03, dy: -0.03).intersects(b)
    }
}
