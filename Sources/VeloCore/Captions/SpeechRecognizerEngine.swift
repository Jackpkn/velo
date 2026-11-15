import Foundation
import Speech

/// Transcription with `SFSpeechRecognizer`, forced on-device. Used on macOS 15
/// and for languages SpeechTranscriber doesn't support.
///
/// Requires Speech Recognition authorization and the
/// `NSSpeechRecognitionUsageDescription` Info.plist key (without it, macOS
/// terminates the app when authorization is requested).
enum SpeechRecognizerEngine {
    static func transcribe(
        audioURL: URL,
        duration: Double,
        locale: Locale,
        progress: @escaping TranscriptionService.ProgressHandler
    ) async throws -> EngineResult {
        try await authorize()

        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw TranscriptionError.localeUnsupported(locale.bcp47Identifier)
        }
        guard recognizer.isAvailable else { throw TranscriptionError.recognizerUnavailable }
        // Callbacks default to the main queue; keep them off it so a busy UI
        // can't stall recognition (and tests without a run loop still work).
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        recognizer.queue = queue

        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.taskHint = .dictation

        let session = RecognitionSession(duration: duration, progress: progress)
        progress(TranscriptionProgress(phase: .transcribing, fraction: 0))

        let fragments = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.start(recognizer: recognizer, request: request, continuation: continuation)
            }
        } onCancel: {
            session.cancel()
        }
        try Task.checkCancellation()
        return EngineResult(localeIdentifier: recognizer.locale.bcp47Identifier, fragments: fragments)
    }

    private static func authorize() async throws {
        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        guard status == .authorized else { throw TranscriptionError.notAuthorized }
    }
}

/// Delegate-driven recognition of one file.
///
/// The delegate API (rather than the result-handler closure) is used because
/// long files are recognized as several utterances: each arrives through
/// `didFinishRecognition`, and only `didFinishSuccessfully` marks the true end.
private final class RecognitionSession: NSObject, SFSpeechRecognitionTaskDelegate, @unchecked Sendable {
    private let duration: Double
    private let progress: TranscriptionService.ProgressHandler
    private let lock = NSLock()
    // Guarded by `lock`.
    private var words: [TranscriptWord] = []
    private var continuation: CheckedContinuation<[TimedFragment], Error>?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var isCancelled = false

    init(duration: Double, progress: @escaping TranscriptionService.ProgressHandler) {
        self.duration = duration
        self.progress = progress
    }

    func start(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechURLRecognitionRequest,
        continuation: CheckedContinuation<[TimedFragment], Error>
    ) {
        lock.lock()
        guard !isCancelled else {
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.continuation = continuation
        self.recognizer = recognizer // the task needs its recognizer alive
        lock.unlock()

        // Created outside the lock: delegate callbacks take it too.
        let newTask = recognizer.recognitionTask(with: request, delegate: self)
        lock.lock()
        let cancelledMeanwhile = isCancelled
        if !cancelledMeanwhile { task = newTask }
        lock.unlock()
        if cancelledMeanwhile { newTask.cancel() }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let task = task
        lock.unlock()
        task?.cancel()
        finish(.failure(CancellationError()))
    }

    // MARK: SFSpeechRecognitionTaskDelegate

    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishRecognition result: SFSpeechRecognitionResult) {
        let segments = result.bestTranscription.segments.map {
            TranscriptWord(text: $0.substring, start: $0.timestamp, end: $0.timestamp + $0.duration)
        }
        guard let first = segments.first else { return }
        lock.lock()
        // Some OS versions resend earlier utterances; replace anything the new
        // result covers instead of duplicating it.
        words.removeAll { $0.start >= first.start }
        words.append(contentsOf: segments)
        lock.unlock()
    }

    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didProcessAudioDuration audioDuration: TimeInterval) {
        guard duration > 0 else { return }
        progress(TranscriptionProgress(phase: .transcribing, fraction: audioDuration / duration))
    }

    func speechRecognitionTaskWasCancelled(_ task: SFSpeechRecognitionTask) {
        finish(.failure(CancellationError()))
    }

    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishSuccessfully successfully: Bool) {
        if successfully {
            finish(.success(()))
            return
        }
        let error = task.error as NSError?
        if let error, Self.isNoSpeech(error) {
            finish(.success(())) // Silence is a valid (empty) transcript, not a failure.
        } else if let error {
            finish(.failure(TranscriptionError.recognitionFailed(error.localizedDescription)))
        } else {
            finish(.failure(TranscriptionError.recognitionFailed("Unknown error.")))
        }
    }

    // MARK: Helpers

    private func finish(_ outcome: Result<Void, Error>) {
        lock.lock()
        let continuation = continuation
        self.continuation = nil
        let words = words
        task = nil
        recognizer = nil
        lock.unlock()

        guard let continuation else { return }
        switch outcome {
        case .success:
            var fragments: [TimedFragment] = []
            for word in words {
                if !fragments.isEmpty { fragments.append(TimedFragment(text: " ")) }
                fragments.append(TimedFragment(text: word.text, start: word.start, end: word.end))
            }
            continuation.resume(returning: fragments)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    /// The Siri/dictation backend reports "no speech detected" as an error
    /// (kAFAssistantErrorDomain 1110) rather than an empty result.
    private static func isNoSpeech(_ error: NSError) -> Bool {
        error.domain == "kAFAssistantErrorDomain" && error.code == 1110
    }
}
