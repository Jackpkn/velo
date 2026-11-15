import AVFoundation
import Foundation
import Speech

/// Transcription with SpeechAnalyzer + SpeechTranscriber (macOS 26+).
///
/// This path needs no Speech Recognition authorization: it never sends audio
/// to a server and Apple doesn't gate it behind the SFSpeechRecognizer prompt.
/// It does need the language's model installed, which the system downloads on
/// request and shares between apps.
@available(macOS 26, *)
enum SpeechAnalyzerEngine {
    static func transcribe(
        audioURL: URL,
        duration: Double,
        locale: Locale,
        progress: @escaping TranscriptionService.ProgressHandler
    ) async throws -> EngineResult {
        guard let supportedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw TranscriptionError.localeUnsupported(locale.bcp47Identifier)
        }

        // Finalized results only (no volatile guesses) with per-run audio time
        // ranges, which is what gives us word-level timing.
        let transcriber = SpeechTranscriber(
            locale: supportedLocale,
            transcriptionOptions: [],
            reportingOptions: [],
            attributeOptions: [.audioTimeRange]
        )
        try await ensureModelInstalled(for: transcriber, locale: supportedLocale, progress: progress)
        try Task.checkCancellation()

        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: audioURL)
        } catch {
            throw TranscriptionError.unreadableMedia(error.localizedDescription)
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        progress(TranscriptionProgress(phase: .transcribing, fraction: 0))

        // Results must be consumed concurrently with analysis or the analyzer stalls.
        let collector = Task { () throws -> [TimedFragment] in
            var fragments: [TimedFragment] = []
            for try await result in transcriber.results {
                if !fragments.isEmpty { fragments.append(TimedFragment(text: " ")) }
                fragments.append(contentsOf: Self.fragments(from: result.text))
                if duration > 0 {
                    let end = result.range.end.seconds
                    if end.isFinite {
                        progress(TranscriptionProgress(phase: .transcribing, fraction: end / duration))
                    }
                }
            }
            return fragments
        }

        do {
            try await withTaskCancellationHandler {
                if let lastSample = try await analyzer.analyzeSequence(from: audioFile) {
                    try await analyzer.finalizeAndFinish(through: lastSample)
                } else {
                    // No audio samples at all: end the results stream cleanly.
                    await analyzer.cancelAndFinishNow()
                }
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
            let fragments = try await collector.value
            try Task.checkCancellation()
            return EngineResult(localeIdentifier: supportedLocale.bcp47Identifier, fragments: fragments)
        } catch {
            collector.cancel()
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw map(error, locale: supportedLocale)
        }
    }

    /// Downloads the language model if it isn't installed yet, reporting progress.
    private static func ensureModelInstalled(
        for transcriber: SpeechTranscriber,
        locale: Locale,
        progress: @escaping TranscriptionService.ProgressHandler
    ) async throws {
        let status = await AssetInventory.status(forModules: [transcriber])
        switch status {
        case .installed:
            return
        case .unsupported:
            throw TranscriptionError.localeUnsupported(locale.bcp47Identifier)
        case .supported, .downloading:
            break
        @unknown default:
            break
        }

        // Apps may hold a limited number of locales; reserving keeps this one
        // from being reclaimed. Failure here (limit reached) isn't fatal: the
        // install request below reports a precise error if it matters.
        _ = try? await AssetInventory.reserve(locale: locale)

        do {
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
                return // Nothing to install after all.
            }
            progress(TranscriptionProgress(phase: .downloadingModel, fraction: 0))
            let observation = request.progress.observe(\.fractionCompleted, options: [.new]) { observed, _ in
                progress(TranscriptionProgress(phase: .downloadingModel, fraction: observed.fractionCompleted))
            }
            defer { observation.invalidate() }
            try await request.downloadAndInstall()
            progress(TranscriptionProgress(phase: .downloadingModel, fraction: 1))
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as TranscriptionError {
            throw error
        } catch {
            throw TranscriptionError.assetsUnavailable(error.localizedDescription)
        }
    }

    /// Splits a result's attributed text into runs with their audio time ranges.
    private static func fragments(from text: AttributedString) -> [TimedFragment] {
        text.runs.map { run in
            let string = String(text[run.range].characters)
            guard let range = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self],
                  range.isValid, !range.isIndefinite
            else { return TimedFragment(text: string) }
            return TimedFragment(text: string, start: range.start.seconds, end: range.end.seconds)
        }
    }

    private static func map(_ error: Error, locale: Locale) -> TranscriptionError {
        if let error = error as? TranscriptionError { return error }
        if let speechError = error as? SFSpeechError {
            switch speechError.code {
            case .noModel, .assetLocaleNotAllocated, .tooManyAssetLocalesAllocated:
                return .assetsUnavailable(speechError.localizedDescription)
            case .cannotAllocateUnsupportedLocale:
                return .localeUnsupported(locale.bcp47Identifier)
            case .insufficientResources:
                return .recognizerUnavailable
            default:
                break
            }
        }
        return .recognitionFailed(error.localizedDescription)
    }
}
