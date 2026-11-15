import AVFoundation
import Foundation
import Testing
@testable import VeloCore

@Suite("Transcription audio pipeline", .serialized)
struct TranscriptionServiceTests {
    private func tempURL(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("velo-\(UUID().uuidString).\(ext)")
    }

    /// Writes a 44.1 kHz stereo sine wave as uncompressed CAF (no encoder needed).
    private func writeTone(to url: URL, seconds: Double) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(seconds * 44_100)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for channel in 0..<2 {
            let samples = try #require(buffer.floatChannelData?[channel])
            for i in 0..<Int(frames) {
                samples[i] = Float(sin(2 * Double.pi * 440 * Double(i) / 44_100) * 0.25)
            }
        }
        try file.write(from: buffer)
        file.close()
    }

    @Test func extractsMonoSixteenKilohertzAudio() async throws {
        let source = tempURL("caf")
        let output = tempURL("caf")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: output)
        }
        try writeTone(to: source, seconds: 1.5)

        let reported = LockedArray()
        let duration = try await AudioExtractor.extract(from: source, to: output) { reported.append($0) }

        #expect(abs(duration - 1.5) < 0.01)
        let file = try AVAudioFile(forReading: output)
        #expect(file.fileFormat.sampleRate == 16_000)
        #expect(file.fileFormat.channelCount == 1)
        #expect(abs(Double(file.length) / 16_000 - 1.5) < 0.05)

        let values = reported.values
        #expect(values.last == 1)
        #expect(values == values.sorted(), "progress must be monotonic")
    }

    @Test func unreadableFileThrowsReadableError() async throws {
        let bogus = tempURL("mov")
        defer { try? FileManager.default.removeItem(at: bogus) }
        try Data("definitely not a movie".utf8).write(to: bogus)

        await #expect(throws: TranscriptionError.self) {
            _ = try await TranscriptionService().transcribe(videoURL: bogus)
        }
    }

    @Test func missingFileThrowsReadableError() async {
        let missing = tempURL("mp4")
        do {
            _ = try await TranscriptionService().transcribe(videoURL: missing)
            Issue.record("expected an error")
        } catch let error as TranscriptionError {
            #expect(error.errorDescription?.isEmpty == false)
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
    }

    @Test func cancellationStopsExtraction() async throws {
        let source = tempURL("caf")
        defer { try? FileManager.default.removeItem(at: source) }
        try writeTone(to: source, seconds: 30)

        let task = Task { try await TranscriptionService().transcribe(videoURL: source) }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func errorMessagesAreUserReadable() {
        let errors: [TranscriptionError] = [
            .notAuthorized, .localeUnsupported("en-US"), .assetsUnavailable(nil), .assetsUnavailable("Offline"),
            .recognizerUnavailable, .noAudioTrack, .unreadableMedia(nil), .recognitionFailed("Boom"),
        ]
        for error in errors {
            let message = error.errorDescription ?? ""
            #expect(message.count > 10)
            #expect(message.last == "." || message.last == "!" || message.hasSuffix("Offline") || message.hasSuffix("Boom"))
        }
        #expect(TranscriptionError.localeUnsupported("fr-FR").errorDescription?.contains("fr-FR") == false)
    }

    @Test func progressClampsFraction() {
        #expect(TranscriptionProgress(phase: .transcribing, fraction: 1.7).fraction == 1)
        #expect(TranscriptionProgress(phase: .transcribing, fraction: -1).fraction == 0)
        #expect(TranscriptionProgress(phase: .transcribing, fraction: .nan).fraction == 0)
    }

    /// Real on-device transcription. Opt-in because it needs speech models (and,
    /// on macOS 15, Speech Recognition permission for the test runner):
    ///
    ///     VELO_SPEECH_TESTS=1 scripts/test.sh --filter realSpeech
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VELO_SPEECH_TESTS"] == "1"))
    func realSpeechIsTranscribedWithWordTimings() async throws {
        let audio = tempURL("aiff")
        defer { try? FileManager.default.removeItem(at: audio) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Samantha", "-o", audio.path, "Hello and welcome to Velo. Today we are testing captions."]
        try say.run()
        say.waitUntilExit()
        try #require(say.terminationStatus == 0)

        let transcript = try await TranscriptionService(locale: Locale(identifier: "en-US")).transcribe(videoURL: audio)
        let text = transcript.plainText.lowercased()
        #expect(text.contains("welcome"))
        #expect(text.contains("caption"))
        #expect(transcript.words.allSatisfy { $0.end >= $0.start && $0.end <= transcript.duration + 0.001 })
        #expect(zip(transcript.words, transcript.words.dropFirst()).allSatisfy { $0.start <= $1.start })

        let srt = SubtitleFormatter.srt(CaptionBuilder().cues(for: transcript))
        print("Engine: \(TranscriptionService.preferredEngine)\n\(srt)")
        #expect(srt.hasPrefix("1\n00:00:0"))
    }
}

/// Thread-safe collector for progress callbacks.
private final class LockedArray: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Double] = []

    func append(_ value: Double) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }

    var values: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
