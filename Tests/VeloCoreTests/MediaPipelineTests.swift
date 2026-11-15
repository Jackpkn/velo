import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import VeloCore

/// End-to-end tests of the recording → finalize → trim pipeline using
/// synthetic frames and audio, so no screen-recording permission is needed.
@Suite("Media pipeline", .serialized)
struct MediaPipelineTests {
    private let base = 1_000.0 // fake host-clock start, like ScreenCaptureKit timestamps

    private func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 48_000)
    }

    private func tempURL(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("velo-\(UUID().uuidString).\(ext)")
    }

    /// Records 3s of synthetic capture with a 1s pause in the middle.
    private func recordSyntheticCapture(to url: URL) async throws -> RecordingTimeline {
        let queue = DispatchQueue(label: "test.capture")
        let writer = try CaptureWriter(
            configuration: .init(outputURL: url, width: 320, height: 240, frameRate: 30, codec: .h264,
                                 audioSources: [.system, .microphone]),
            queue: queue
        )

        let frameDuration = 1.0 / 30
        let audioChunk = 1024.0 / 48_000
        var nextAudio = base
        var paused = false, resumed = false

        for frame in 0..<90 {
            let t = base + Double(frame) * frameDuration
            if t >= base + 1, !paused { writer.pause(at: time(base + 1)); paused = true }
            if t >= base + 2, !resumed { writer.resume(at: time(base + 2)); resumed = true }

            queue.sync { writer.appendVideo(Synth.video(pts: time(t))) }
            while nextAudio < t + frameDuration {
                let pts = time(nextAudio)
                queue.sync {
                    writer.appendAudio(Synth.audio(pts: pts), from: .system)
                    writer.appendAudio(Synth.audio(pts: pts), from: .microphone)
                }
                nextAudio += audioChunk
            }
            // Give the realtime encoder a moment, like a real 30 fps source would.
            try await Task.sleep(for: .milliseconds(2))
        }
        return try await writer.finish(at: time(base + 3))
    }

    private func load(_ url: URL) async throws -> (duration: Double, video: Int, audio: Int) {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let video = try await asset.loadTracks(withMediaType: .video).count
        let audio = try await asset.loadTracks(withMediaType: .audio).count
        return (duration, video, audio)
    }

    @Test func recordsFinalizesAndTrims() async throws {
        let capture = tempURL("mov"), final = tempURL("mp4"), trimmed = tempURL("mp4")
        defer { [capture, final, trimmed].forEach { try? FileManager.default.removeItem(at: $0) } }

        // 1. Realtime capture: pause removed, one track per audio source.
        let timeline = try await recordSyntheticCapture(to: capture)
        #expect(timeline.pauses.count == 1)
        let raw = try await load(capture)
        #expect(raw.video == 1)
        #expect(raw.audio == 2)
        #expect(abs(raw.duration - 2.0) < 0.1, "paused second must be removed; got \(raw.duration)")

        // 2. Finalize: audio mixed into a single track, video kept.
        try await MediaProcessor.finalize(capture: capture, to: final)
        let finished = try await load(final)
        #expect(finished.video == 1)
        #expect(finished.audio == 1)
        #expect(abs(finished.duration - 2.0) < 0.1)

        // 3. Trim: frame-accurate cut.
        try await MediaProcessor.trim(final, to: trimmed, start: 0.5, end: 1.5)
        let cut = try await load(trimmed)
        #expect(cut.video == 1)
        #expect(cut.audio == 1)
        #expect(abs(cut.duration - 1.0) < 0.1, "got \(cut.duration)")
    }

    @Test func finishWithoutFramesFails() async throws {
        let url = tempURL("mov")
        let writer = try CaptureWriter(
            configuration: .init(outputURL: url, width: 320, height: 240, frameRate: 30, codec: .h264, audioSources: []),
            queue: DispatchQueue(label: "test.empty")
        )
        await #expect(throws: CaptureWriter.WriterError.self) {
            _ = try await writer.finish()
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func extendsStaticScreenToStopTime() async throws {
        // A static screen yields a single frame; the video must still last until stop.
        let url = tempURL("mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let queue = DispatchQueue(label: "test.static")
        let writer = try CaptureWriter(
            configuration: .init(outputURL: url, width: 320, height: 240, frameRate: 30, codec: .hevc, audioSources: []),
            queue: queue
        )
        queue.sync { writer.appendVideo(Synth.video(pts: time(base))) }
        _ = try await writer.finish(at: time(base + 2.5))
        let info = try await load(url)
        #expect(abs(info.duration - 2.5) < 0.1, "got \(info.duration)")
    }
}

/// Synthetic media sample factory.
enum Synth {
    static func video(pts: CMTime, width: Int = 320, height: Int = 240) -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixelBuffer
        )
        let buffer = pixelBuffer!
        CVPixelBufferLockBaseAddress(buffer, [])
        for plane in 0..<CVPixelBufferGetPlaneCount(buffer) {
            if let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) {
                memset(base, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane))
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])

        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: format!,
            sampleTiming: &timing, sampleBufferOut: &sample
        )
        return sample!
    }

    static func audio(pts: CMTime, frames: Int = 1024) -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
            mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format
        )
        let byteCount = frames * 8
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
            blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: byteCount,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block!, offsetIntoDestination: 0, dataLength: byteCount)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block!, formatDescription: format!,
            sampleCount: frames, presentationTimeStamp: pts, packetDescriptions: nil, sampleBufferOut: &sample
        )
        return sample!
    }
}

@Suite("Audio-only recording", .serialized)
struct AudioOnlyRecordingTests {
    private func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 48_000) }

    @Test func recordsFinalizesAndTrimsAudioOnly() async throws {
        let capture = FileManager.default.temporaryDirectory.appendingPathComponent("velo-audio-\(UUID().uuidString).mov")
        let final = capture.deletingPathExtension().appendingPathExtension("m4a")
        let trimmed = FileManager.default.temporaryDirectory.appendingPathComponent("velo-audio-trim-\(UUID().uuidString).m4a")
        defer { [capture, final, trimmed].forEach { try? FileManager.default.removeItem(at: $0) } }

        let queue = DispatchQueue(label: "test.audio")
        let writer = try CaptureWriter(
            configuration: .audioOnly(outputURL: capture, audioSources: [.system, .microphone]),
            queue: queue
        )
        // 2 s of audio starting at an arbitrary host time; the clock starts at the first sample.
        var t = 500.0
        while t < 502 {
            let pts = time(t)
            queue.sync {
                writer.appendAudio(Synth.audio(pts: pts), from: .system)
                writer.appendAudio(Synth.audio(pts: pts), from: .microphone)
            }
            t += 1024.0 / 48_000
        }
        let timeline = try await writer.finish(at: time(502))
        #expect(timeline.origin == time(500))

        try await MediaProcessor.finalize(capture: capture, to: final)
        let asset = AVURLAsset(url: final)
        #expect(try await asset.loadTracks(withMediaType: .video).isEmpty)
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
        #expect(abs(try await asset.load(.duration).seconds - 2) < 0.1)

        try await MediaProcessor.trim(final, to: trimmed, start: 0.5, end: 1.5)
        #expect(abs(try await AVURLAsset(url: trimmed).load(.duration).seconds - 1) < 0.1)
    }

    @Test func audioOnlyNeedsASource() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("velo-none-\(UUID().uuidString).mov")
        #expect(throws: CaptureWriter.WriterError.self) {
            _ = try CaptureWriter(configuration: .audioOnly(outputURL: url, audioSources: []), queue: DispatchQueue(label: "t"))
        }
    }

    @Test func libraryListsAudioRecordings() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-lib-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = RecordingLibrary(directory: dir)
        try library.prepare()
        try Data([0]).write(to: library.newRecordingURL(pathExtension: "m4a"))
        let recordings = try library.recordings()
        #expect(recordings.count == 1)
        #expect(recordings[0].isAudioOnly)
    }

    @Test func optionsToleratesUnknownModes() throws {
        let options = try JSONDecoder().decode(RecordingOptions.self, from: Data(#"{"mode":"hologram","hideNotifications":false}"#.utf8))
        #expect(options.mode == .display)
        #expect(!options.hideNotifications)
        #expect(try JSONDecoder().decode(RecordingOptions.self, from: Data(#"{"mode":"camera"}"#.utf8)).mode == .camera)
    }

    @Test func stitchesVideoClipsAndSidecars() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-stitch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let clip1 = dir.appendingPathComponent("clip1.mp4")
        let clip2 = dir.appendingPathComponent("clip2.mp4")
        let stitched = dir.appendingPathComponent("combined.mp4")

        try await makeMiniClip(to: clip1, seconds: 1.2)
        try await makeMiniClip(to: clip2, seconds: 1.2)

        try InteractionLog(
            captureSize: CGSize(width: 320, height: 240), duration: 1.2,
            events: [InteractionEvent(time: 0.3, x: 0.2, y: 0.2, kind: .leftClick)]
        ).write(to: RecordingLibrary.sidecarURL(for: clip1))

        try InteractionLog(
            captureSize: CGSize(width: 320, height: 240), duration: 1.2,
            events: [InteractionEvent(time: 0.5, x: 0.8, y: 0.8, kind: .leftClick)]
        ).write(to: RecordingLibrary.sidecarURL(for: clip2))

        let durations = try await MediaProcessor.stitch([clip1, clip2], to: stitched)
        MediaProcessor.stitchSidecars(for: [clip1, clip2], durations: durations, to: stitched)

        let total = try await AVURLAsset(url: stitched).load(.duration).seconds
        #expect(abs(total - 2.4) < 0.25)

        let mergedLog = try InteractionLog.read(from: RecordingLibrary.sidecarURL(for: stitched))
        #expect(mergedLog.events.count == 2)
        #expect(abs(mergedLog.events[1].time - (durations[0] + 0.5)) < 0.01)
    }

    private func makeMiniClip(to output: URL, seconds: Double) async throws {
        let capture = output.deletingPathExtension().appendingPathExtension("mov")
        defer { try? FileManager.default.removeItem(at: capture) }
        let queue = DispatchQueue(label: "test.stitch")
        let writer = try CaptureWriter(
            configuration: .init(outputURL: capture, width: 320, height: 240, frameRate: 30, codec: .h264, audioSources: [.microphone]),
            queue: queue
        )
        let frames = Int((seconds * 30).rounded())
        var nextAudio = 200.0
        for f in 0..<frames {
            let t = 200.0 + Double(f) / 30.0
            let pts = CMTime(seconds: t, preferredTimescale: 48_000)
            queue.sync { writer.appendVideo(Synth.video(pts: pts)) }
            while nextAudio < t + 1.0 / 30 {
                let aPts = CMTime(seconds: nextAudio, preferredTimescale: 48_000)
                queue.sync { writer.appendAudio(Synth.audio(pts: aPts), from: .microphone) }
                nextAudio += 1024.0 / 48_000
            }
            try await Task.sleep(for: .milliseconds(1))
        }
        _ = try await writer.finish(at: CMTime(seconds: 200 + seconds, preferredTimescale: 48_000))
        try await MediaProcessor.finalize(capture: capture, to: output)
    }
}
