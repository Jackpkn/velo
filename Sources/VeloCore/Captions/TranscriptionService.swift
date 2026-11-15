import Foundation
import Speech

/// Why a transcription failed, phrased for display to the user.
public enum TranscriptionError: LocalizedError, Equatable, Sendable {
    /// The user denied (or a profile restricts) Speech Recognition. Only the
    /// macOS 15 fallback engine needs this permission.
    case notAuthorized
    /// No on-device speech model exists for this language.
    case localeUnsupported(String)
    /// The language model needs downloading and that failed (offline, disk full…).
    case assetsUnavailable(String?)
    /// On-device recognition is temporarily unavailable (e.g. Siri & Dictation disabled).
    case recognizerUnavailable
    /// The file has no audio to transcribe.
    case noAudioTrack
    /// The file couldn't be opened or decoded.
    case unreadableMedia(String?)
    /// The speech engine reported an error.
    case recognitionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notAuthorized:
            "Velo needs Speech Recognition access to create captions. Allow it in System Settings › Privacy & Security › Speech Recognition."
        case .localeUnsupported(let locale):
            "On-device transcription isn't available for \(Self.languageName(locale))."
        case .assetsUnavailable(let reason):
            "The speech model couldn't be downloaded" + (reason.map { ": \($0)" } ?? ". Check your internet connection and try again.")
        case .recognizerUnavailable:
            "Speech recognition is currently unavailable on this Mac. Make sure Siri & Dictation aren't disabled, then try again."
        case .noAudioTrack:
            "This recording has no audio to transcribe."
        case .unreadableMedia(let reason):
            "The recording's audio couldn't be read" + (reason.map { ": \($0)" } ?? ".")
        case .recognitionFailed(let reason):
            "Transcription failed: \(reason)"
        }
    }

    private static func languageName(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }
}

/// Progress of a running transcription. Phases run in order; `fraction` is
/// 0...1 within the current phase (model download only happens once per language).
public struct TranscriptionProgress: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case extractingAudio
        case downloadingModel
        case transcribing
    }

    public var phase: Phase
    public var fraction: Double

    public init(phase: Phase, fraction: Double) {
        self.phase = phase
        self.fraction = min(1, max(0, fraction.isFinite ? fraction : 0))
    }
}

/// Transcribes the speech in a recording, entirely on-device.
///
/// On macOS 26+ this uses `SpeechAnalyzer` + `SpeechTranscriber`: the modern
/// long-form model, no permission prompt, models managed by the system
/// (downloaded once per language). On macOS 15, or for languages
/// SpeechTranscriber doesn't cover, it falls back to `SFSpeechRecognizer` with
/// `requiresOnDeviceRecognition`, so audio never leaves the Mac either way.
///
/// Cancel by cancelling the calling Task; a `CancellationError` is thrown.
public struct TranscriptionService: Sendable {
    public enum Engine: String, Sendable {
        /// SpeechAnalyzer/SpeechTranscriber (macOS 26+). Needs no authorization.
        case speechAnalyzer
        /// SFSpeechRecognizer on-device. Needs Speech Recognition authorization.
        case speechRecognizer
    }

    public typealias ProgressHandler = @Sendable (TranscriptionProgress) -> Void

    /// Language spoken in the recordings.
    public var locale: Locale

    public init(locale: Locale = .current) {
        self.locale = locale
    }

    /// The engine `transcribe` will try first on this system. Useful to decide
    /// whether to explain the Speech Recognition prompt before starting.
    public static var preferredEngine: Engine {
        if #available(macOS 26, *), SpeechTranscriber.isAvailable {
            return .speechAnalyzer
        }
        return .speechRecognizer
    }

    /// Transcribes the audio of `videoURL`.
    ///
    /// - Parameter progress: called from arbitrary threads; hop to the main actor for UI.
    /// - Returns: a transcript in file time (an empty transcript if nobody speaks).
    public func transcribe(
        videoURL: URL,
        progress: @escaping ProgressHandler = { _ in }
    ) async throws -> Transcript {
        let audioURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("Velo-transcription-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: audioURL) }

        let duration = try await AudioExtractor.extract(from: videoURL, to: audioURL) { fraction in
            progress(TranscriptionProgress(phase: .extractingAudio, fraction: fraction))
        }
        try Task.checkCancellation()

        let result: EngineResult
        if #available(macOS 26, *), SpeechTranscriber.isAvailable {
            do {
                result = try await SpeechAnalyzerEngine.transcribe(
                    audioURL: audioURL, duration: duration, locale: locale, progress: progress
                )
            } catch TranscriptionError.localeUnsupported {
                // The legacy recognizer covers some languages the new model doesn't.
                result = try await SpeechRecognizerEngine.transcribe(
                    audioURL: audioURL, duration: duration, locale: locale, progress: progress
                )
            }
        } else {
            result = try await SpeechRecognizerEngine.transcribe(
                audioURL: audioURL, duration: duration, locale: locale, progress: progress
            )
        }
        try Task.checkCancellation()

        let words = TranscriptAssembler.words(from: result.fragments)
            .filter { !$0.text.isEmpty }
            .map { word in
                // Engines occasionally overshoot the end of the media by a few ms.
                TranscriptWord(text: word.text, start: min(word.start, duration), end: min(word.end, duration))
            }
        progress(TranscriptionProgress(phase: .transcribing, fraction: 1))
        return Transcript(locale: result.localeIdentifier, duration: duration, words: words)
    }
}

/// Raw output shared by both engines, assembled into words by `TranscriptAssembler`.
struct EngineResult {
    var localeIdentifier: String
    var fragments: [TimedFragment]
}

extension Locale {
    /// `en-US` style identifier, the form WebVTT and HTML `lang` expect.
    var bcp47Identifier: String { identifier(.bcp47) }
}
