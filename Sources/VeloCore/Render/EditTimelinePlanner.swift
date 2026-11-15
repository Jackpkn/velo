import AVFoundation
import CoreMedia
import Foundation

/// A contiguous kept range of the source media mapped onto the edited timeline at `rate`.
public struct EditedSegment: Equatable, Codable, Sendable {
    public var sourceStart: Double
    public var sourceEnd: Double
    public var editedStart: Double
    public var rate: Double

    public init(sourceStart: Double, sourceEnd: Double, editedStart: Double, rate: Double = 1.0) {
        self.sourceStart = sourceStart
        self.sourceEnd = max(sourceStart, sourceEnd)
        self.editedStart = editedStart
        self.rate = max(0.25, min(rate, 8.0))
    }

    public var sourceDuration: Double { max(0, sourceEnd - sourceStart) }
    public var editedDuration: Double { sourceDuration / rate }
    public var editedEnd: Double { editedStart + editedDuration }

    public func editedTime(forSource time: Double) -> Double {
        editedStart + (time - sourceStart) / rate
    }

    public func sourceTime(forEdited time: Double) -> Double {
        sourceStart + (time - editedStart) * rate
    }
}

/// Complete mapping between source media time and the non-destructive edited timeline.
public struct EditTimelinePlan: Equatable, Sendable {
    public let segments: [EditedSegment]
    public let totalEditedDuration: Double

    public init(segments: [EditedSegment]) {
        self.segments = segments
        self.totalEditedDuration = segments.last?.editedEnd ?? 0
    }

    public var isEmpty: Bool { segments.isEmpty || totalEditedDuration <= 0 }

    /// True when no trims, cuts, or speed changes alter the source timeline.
    public func isIdentity(forSourceDuration duration: Double) -> Bool {
        guard segments.count == 1 else { return false }
        let s = segments[0]
        return abs(s.sourceStart) < 0.01
            && abs(s.sourceEnd - duration) < 0.02
            && abs(s.rate - 1.0) < 0.001
    }

    /// Maps a source-time instant to edited time, returning `nil` if cut away.
    public func editedTime(forSource time: Double) -> Double? {
        for segment in segments {
            if time >= segment.sourceStart - 1e-6 && time <= segment.sourceEnd + 1e-6 {
                let clamped = min(max(time, segment.sourceStart), segment.sourceEnd)
                return segment.editedTime(forSource: clamped)
            }
        }
        return nil
    }

    /// Maps a source-time boundary to the edited timeline, snapping cut interiors to the seam.
    public func boundaryEditedTime(forSource time: Double) -> Double {
        guard let first = segments.first else { return 0 }
        if time <= first.sourceStart { return 0 }
        for segment in segments {
            if time <= segment.sourceStart {
                return segment.editedStart
            }
            if time <= segment.sourceEnd {
                return segment.editedTime(forSource: time)
            }
        }
        return totalEditedDuration
    }

    /// Maps an edited-time instant back into source media seconds.
    public func sourceTime(forEdited time: Double) -> Double {
        guard let first = segments.first else { return 0 }
        if time <= 0 { return first.sourceStart }
        for segment in segments where time <= segment.editedEnd + 1e-6 {
            let clamped = min(max(time, segment.editedStart), segment.editedEnd)
            return segment.sourceTime(forEdited: clamped)
        }
        return segments.last?.sourceEnd ?? 0
    }

    /// Re-bases all `InteractionLog` streams onto the edited timeline.
    public func remap(log: InteractionLog) -> InteractionLog {
        let remappedEvents: [InteractionEvent] = log.events.compactMap { event in
            guard let t = editedTime(forSource: event.time) else { return nil }
            var copy = event
            copy.time = t
            return copy
        }

        let remappedCursor: [CursorSample] = log.cursor.compactMap { sample in
            guard let t = editedTime(forSource: sample.time) else { return nil }
            var copy = sample
            copy.time = t
            return copy
        }

        let remappedKeystrokes: [KeystrokeEvent] = log.keystrokes.compactMap { key in
            let s = boundaryEditedTime(forSource: key.time)
            let e = boundaryEditedTime(forSource: key.time + key.duration)
            guard e > s + 0.01 else { return nil }
            var copy = key
            copy.time = s
            copy.duration = max(0.35, e - s)
            return copy
        }

        let remappedChapters = remap(chapters: log.chapters)

        var remappedContexts: [ContextSample] = []
        for segment in segments {
            if var active = log.contextTimeline.last(where: { $0.time <= segment.sourceStart }) {
                active.time = segment.editedStart
                if remappedContexts.last?.sameDestination(as: active) != true {
                    remappedContexts.append(active)
                }
            }
            for ctx in log.contextTimeline where ctx.time > segment.sourceStart && ctx.time <= segment.sourceEnd {
                var shifted = ctx
                shifted.time = segment.editedTime(forSource: ctx.time)
                if remappedContexts.last?.sameDestination(as: shifted) != true {
                    remappedContexts.append(shifted)
                }
            }
        }

        return InteractionLog(
            captureSize: CGSize(width: log.captureWidth, height: log.captureHeight),
            duration: totalEditedDuration,
            events: remappedEvents,
            cursor: remappedCursor,
            systemCursorHidden: log.systemCursorHidden,
            contextTimeline: remappedContexts,
            keystrokes: remappedKeystrokes,
            chapters: remappedChapters
        )
    }

    public func remap(annotations: [AnnotationOverlay]) -> [AnnotationOverlay] {
        annotations.compactMap { overlay in
            let newStart = boundaryEditedTime(forSource: overlay.start)
            let newEnd = boundaryEditedTime(forSource: overlay.end)
            guard newEnd > newStart + 0.02 else { return nil }
            var copy = overlay
            copy.start = newStart
            copy.end = newEnd
            return copy
        }
    }

    public func remap(zoomSegments: [ZoomSegment]) -> [ZoomSegment] {
        zoomSegments.compactMap { seg in
            let inStart = boundaryEditedTime(forSource: seg.zoomInStart)
            let inEnd = boundaryEditedTime(forSource: seg.zoomInEnd)
            let outStart = boundaryEditedTime(forSource: seg.zoomOutStart)
            let outEnd = boundaryEditedTime(forSource: seg.zoomOutEnd)
            guard outEnd > inStart + 0.05 else { return nil }
            let focuses: [ZoomSegment.Focus] = seg.focuses.compactMap { f in
                let t = editedTime(forSource: f.time) ?? boundaryEditedTime(forSource: f.time)
                return ZoomSegment.Focus(time: t, x: f.x, y: f.y)
            }
            return ZoomSegment(
                zoomInStart: inStart,
                zoomInEnd: max(inStart, inEnd),
                zoomOutStart: max(inEnd, outStart),
                zoomOutEnd: max(outStart, outEnd),
                focuses: focuses
            )
        }
    }

    public func remap(captions: [CaptionCue]) -> [CaptionCue] {
        captions.compactMap { cue in
            let s = boundaryEditedTime(forSource: cue.start)
            let e = boundaryEditedTime(forSource: cue.end)
            guard e > s + 0.05 else { return nil }
            return CaptionCue(start: s, end: e, lines: cue.lines)
        }
    }

    public func remap(chapters: [ChapterMarker]) -> [ChapterMarker] {
        chapters.compactMap { ch in
            // Snap chapters within 0.25s of a kept boundary, drop chapters completely inside a cut.
            let t: Double
            if let exact = editedTime(forSource: ch.time) {
                t = exact
            } else {
                return nil
            }
            return ChapterMarker(id: ch.id, time: t, title: ch.title)
        }
    }
}

/// Converts trims, cut ranges, and speed segments into normalized non-overlapping `EditedSegment`s.
public enum KeptSegmentPlanner {
    public static func plan(sourceDuration: Double, settings: EditSettings) -> EditTimelinePlan {
        guard sourceDuration > 0 else { return EditTimelinePlan(segments: []) }
        let trimStart = min(max(0, settings.trimStart ?? 0), sourceDuration)
        let trimEnd = min(max(trimStart, settings.trimEnd ?? sourceDuration), sourceDuration)
        guard trimEnd - trimStart > 0.01 else { return EditTimelinePlan(segments: []) }

        // 1. Merge overlapping cuts inside [trimStart, trimEnd].
        let normalizedCuts = mergeCuts(settings.cutRanges, within: trimStart...trimEnd)

        // 2. Subtract cuts to find kept intervals.
        var keptWindows: [ClosedRange<Double>] = []
        var cursor = trimStart
        for cut in normalizedCuts {
            if cut.start > cursor + 0.01 {
                keptWindows.append(cursor...cut.start)
            }
            cursor = max(cursor, cut.end)
        }
        if trimEnd > cursor + 0.01 {
            keptWindows.append(cursor...trimEnd)
        }

        // 3. Split each kept window across speed-segment boundaries and apply global speed.
        let normalizedSpeeds = normalizeSpeedSegments(settings.speedSegments)
        let globalSpeed = max(0.25, min(settings.globalSpeed, 4.0))

        var segments: [EditedSegment] = []
        var editedClock = 0.0

        for window in keptWindows {
            var cuts = [window.lowerBound, window.upperBound]
            for seg in normalizedSpeeds {
                if seg.start > window.lowerBound && seg.start < window.upperBound {
                    cuts.append(seg.start)
                }
                if seg.end > window.lowerBound && seg.end < window.upperBound {
                    cuts.append(seg.end)
                }
            }
            let points = cuts.sorted()
            for idx in 0..<(points.count - 1) {
                let a = points[idx]
                let b = points[idx + 1]
                guard b - a > 0.01 else { continue }
                let mid = (a + b) * 0.5
                let localRate = normalizedSpeeds.first { mid >= $0.start && mid <= $0.end }?.rate ?? 1.0
                let effectiveRate = max(0.25, min(localRate * globalSpeed, 8.0))

                if let prev = segments.last,
                   abs(prev.sourceEnd - a) < 1e-4,
                   abs(prev.rate - effectiveRate) < 1e-4 {
                    segments[segments.count - 1].sourceEnd = b
                    editedClock = segments[segments.count - 1].editedEnd
                } else {
                    let seg = EditedSegment(
                        sourceStart: a,
                        sourceEnd: b,
                        editedStart: editedClock,
                        rate: effectiveRate
                    )
                    segments.append(seg)
                    editedClock = seg.editedEnd
                }
            }
        }

        return EditTimelinePlan(segments: segments)
    }

    private static func mergeCuts(_ cuts: [CutRange], within bounds: ClosedRange<Double>) -> [CutRange] {
        let clamped: [CutRange] = cuts.compactMap { cut in
            let s = min(max(cut.start, bounds.lowerBound), bounds.upperBound)
            let e = min(max(cut.end, bounds.lowerBound), bounds.upperBound)
            guard e - s > 0.01 else { return nil }
            return CutRange(id: cut.id, start: s, end: e)
        }.sorted { $0.start < $1.start }

        var merged: [CutRange] = []
        for cut in clamped {
            if let last = merged.last, cut.start <= last.end + 0.01 {
                merged[merged.count - 1].end = max(last.end, cut.end)
            } else {
                merged.append(cut)
            }
        }
        return merged
    }

    private static func normalizeSpeedSegments(_ segments: [SpeedSegment]) -> [SpeedSegment] {
        let sorted = segments.filter { $0.duration > 0.05 }.sorted { $0.start < $1.start }
        var resolved: [SpeedSegment] = []
        for seg in sorted {
            if let last = resolved.last, seg.start < last.end {
                let clippedStart = last.end
                if seg.end - clippedStart > 0.05 {
                    resolved.append(SpeedSegment(id: seg.id, start: clippedStart, end: seg.end, rate: seg.rate))
                }
            } else {
                resolved.append(seg)
            }
        }
        return resolved
    }
}

/// Automatically detects idle periods without clicks or speech and speeds them up.
public enum SpeedPlanner {
    public static func suggestIdleSpeedups(
        duration: Double,
        events: [InteractionEvent],
        transcript: Transcript? = nil,
        minimumIdleGap: Double = 3.5,
        edgePadding: Double = 0.65,
        rate: Double = 2.5
    ) -> [SpeedSegment] {
        guard duration > minimumIdleGap else { return [] }

        var busy: [ClosedRange<Double>] = []
        for event in events {
            let lo = max(0, event.time - 1.2)
            let hi = min(duration, event.time + 1.2)
            if hi > lo { busy.append(lo...hi) }
        }
        if let words = transcript?.words {
            for word in words {
                let lo = max(0, word.start - 0.35)
                let hi = min(duration, word.end + 0.35)
                if hi > lo { busy.append(lo...hi) }
            }
        }
        guard !busy.isEmpty else { return [] }

        let sorted = busy.sorted { $0.lowerBound < $1.lowerBound }
        var merged: [ClosedRange<Double>] = []
        for range in sorted {
            if let last = merged.last, range.lowerBound <= last.upperBound + 0.25 {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }

        var gaps: [SpeedSegment] = []
        var cursor = 0.0
        for range in merged {
            let s = cursor + edgePadding
            let e = range.lowerBound - edgePadding
            if e - s >= minimumIdleGap {
                gaps.append(SpeedSegment(start: s, end: e, rate: rate))
            }
            cursor = max(cursor, range.upperBound)
        }
        let tailStart = cursor + edgePadding
        let tailEnd = duration - edgePadding
        if tailEnd - tailStart >= minimumIdleGap {
            gaps.append(SpeedSegment(start: tailStart, end: tailEnd, rate: rate))
        }
        return gaps
    }
}

/// Detects removable silent spans from either a word-timed transcript or the audio waveform.
public enum AudioSilenceDetector {
    /// Finds silent spans between spoken words (plus long leading/trailing silence).
    public static func detectSilences(
        in transcript: Transcript,
        minimumSilence: Double = 0.9,
        padding: Double = 0.12
    ) -> [CutRange] {
        let words = transcript.words.sorted { $0.start < $1.start }
        guard !words.isEmpty else { return [] }

        var cuts: [CutRange] = []
        if let first = words.first, first.start - padding >= minimumSilence {
            cuts.append(CutRange(start: 0, end: max(0, first.start - padding)))
        }
        for i in 0..<(words.count - 1) {
            let gapStart = words[i].end + padding
            let gapEnd = words[i + 1].start - padding
            if gapEnd - gapStart >= minimumSilence {
                cuts.append(CutRange(start: gapStart, end: gapEnd))
            }
        }
        if let last = words.last, (transcript.duration - last.end - padding) >= minimumSilence {
            let tailStart = last.end + padding
            if tailStart < transcript.duration - 0.1 {
                cuts.append(CutRange(start: tailStart, end: transcript.duration))
            }
        }
        return cuts
    }

    /// Reads the mixed audio track(s) at 16 kHz mono and returns quiet windows below `thresholdDB`.
    public static func detectWaveformSilences(
        in assetURL: URL,
        minimumSilence: Double = 0.85,
        thresholdDB: Float = -42,
        padding: Double = 0.10
    ) async throws -> [CutRange] {
        let asset = AVURLAsset(url: assetURL)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else { return [] }

        let duration = try await asset.load(.duration).seconds
        let reader = try AVAssetReader(asset: asset)
        let sampleRate = 16_000.0
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? MediaProcessor.ProcessingError.failed(reader.error)
        }

        let windowSamples = Int(sampleRate * 0.05) // 50 ms RMS windows
        var bucketSumSq: Double = 0
        var bucketCount = 0
        var windowDB: [Float] = []
        windowDB.reserveCapacity(Int(duration * 20) + 16)

        while let sampleBuffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            var length = 0
            var pointer: UnsafeMutablePointer<Int8>?
            let status = CMBlockBufferGetDataPointer(
                block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer
            )
            guard status == noErr, let ptr = pointer, length >= 4 else { continue }

            let floatCount = length / MemoryLayout<Float>.size
            let floats = UnsafeRawPointer(ptr).assumingMemoryBound(to: Float.self)
            for i in 0..<floatCount {
                let v = Double(floats[i])
                bucketSumSq += v * v
                bucketCount += 1
                if bucketCount >= windowSamples {
                    let rms = sqrt(bucketSumSq / Double(bucketCount))
                    let db = rms > 1e-6 ? Float(20.0 * log10(rms)) : -96.0
                    windowDB.append(db)
                    bucketSumSq = 0
                    bucketCount = 0
                }
            }
        }

        let windowDuration = Double(windowSamples) / sampleRate
        var cuts: [CutRange] = []
        var silentStartIndex: Int?

        for (i, db) in windowDB.enumerated() {
            let isSilent = db < thresholdDB
            if isSilent {
                if silentStartIndex == nil { silentStartIndex = i }
            } else if let startIdx = silentStartIndex {
                appendSilenceCut(
                    startIndex: startIdx, endIndex: i,
                    windowDuration: windowDuration, padding: padding,
                    minimumSilence: minimumSilence, into: &cuts
                )
                silentStartIndex = nil
            }
        }
        if let startIdx = silentStartIndex {
            appendSilenceCut(
                startIndex: startIdx, endIndex: windowDB.count,
                windowDuration: windowDuration, padding: padding,
                minimumSilence: minimumSilence, into: &cuts
            )
        }
        return cuts
    }

    private static func appendSilenceCut(
        startIndex: Int,
        endIndex: Int,
        windowDuration: Double,
        padding: Double,
        minimumSilence: Double,
        into cuts: inout [CutRange]
    ) {
        let rawStart = Double(startIndex) * windowDuration + padding
        let rawEnd = Double(endIndex) * windowDuration - padding
        if rawEnd - rawStart >= minimumSilence {
            cuts.append(CutRange(start: rawStart, end: rawEnd))
        }
    }
}
