import AppKit
import CoreMedia
import ScreenCaptureKit
import VeloCore

/// Drives a recording from "press Record" to a finished file in the library.
///
///     idle → (selectingArea) → countingDown → starting → recording ⇄ paused → finishing → idle
///
/// All UI state lives here and is published to the control bar, menu bar and
/// recorder window. Heavy work (encoding, file I/O) happens off the main actor.
@MainActor
final class RecordingCoordinator: ObservableObject {
    enum Phase: Equatable {
        case idle
        case selectingArea
        case countingDown(Int)
        case starting
        case recording
        case paused
        case finishing

        var isIdle: Bool { self == .idle }
        var isCapturing: Bool { self == .recording || self == .paused }
    }

    enum CoordinatorError: LocalizedError {
        case screenRecordingDenied
        case noDisplay
        case windowUnavailable

        var errorDescription: String? {
            switch self {
            case .screenRecordingDenied:
                "Turn on Velo in System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen Velo.\n\nIf Velo is already switched on, select it, remove it with the – button, and add it again. An entry left over from an older build no longer matches."
            case .noDisplay:
                "No display is available to record."
            case .windowUnavailable:
                "The selected window is no longer available. Pick another window and try again."
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var elapsed: Double = 0

    /// Called after a recording has been saved.
    var onRecordingSaved: ((Recording) -> Void)?
    /// Called right before capture starts so the app can hide setup UI.
    var onWillStartCapture: (() -> Void)?

    private let store: OptionsStore
    private let library: RecordingLibrary
    private let camera = CameraController()
    private let bubble: CameraBubbleController
    private let controlBar = OverlayController<ControlBarView>(size: CGSize(width: 220, height: 46))
    private let countdown = OverlayController<CountdownView>(size: CGSize(width: 180, height: 180), level: .screenSaver)
    private let interactions = InteractionRecorder()

    private var startTask: Task<Void, Never>?
    private var timer: Timer?
    private var session: ActiveSession?
    private var isPreviewingCamera = false
    private var didRequestScreenAccess = false

    private struct ActiveSession {
        var recorder: ScreenRecorder
        var writer: CaptureWriter
        var target: CaptureTarget
        var captureURL: URL
        var showsCursor: Bool
    }

    init(store: OptionsStore, library: RecordingLibrary) {
        self.store = store
        self.library = library
        bubble = CameraBubbleController(session: camera.session)
        bubble.onHideRequested = { [weak self] in
            self?.store.options.cameraEnabled = false
            self?.refreshCamera()
        }
    }

    // MARK: - Camera preview

    /// Shows the bubble while the recorder window is open so the user can frame themselves.
    func setCameraPreview(active: Bool) {
        isPreviewingCamera = active
        refreshCamera()
    }

    func refreshCamera() {
        let wanted = store.options.cameraEnabled && (isPreviewingCamera || phase != .idle)
        if wanted {
            Task {
                guard await Permissions.requestAccess(for: .video) else { return }
                camera.start(deviceID: store.options.cameraID)
                bubble.show(on: preferredScreen())
            }
        } else {
            bubble.hide()
            camera.stop()
        }
    }

    // MARK: - Commands

    func toggleRecording() {
        switch phase {
        case .idle: startRecording()
        case .recording, .paused: stopRecording()
        case .countingDown, .selectingArea, .starting: cancelRecording()
        case .finishing: break
        }
    }

    func startRecording() {
        guard phase.isIdle else { return }
        // Leave .idle immediately so double-presses are ignored and the camera
        // bubble stays up when the recorder window closes.
        phase = .starting
        startTask = Task { await runStart() }
    }

    func togglePause() {
        guard let session else { return }
        switch phase {
        case .recording:
            session.writer.pause()
            phase = .paused
        case .paused:
            session.writer.resume()
            phase = .recording
        default:
            break
        }
    }

    func stopRecording() {
        guard phase.isCapturing else { return }
        Task { await runStop() }
    }

    func confirmCancel() {
        let alert = NSAlert()
        alert.messageText = "Discard this recording?"
        alert.informativeText = "The video will be deleted. This can't be undone."
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Keep Recording")
        alert.buttons.first?.hasDestructiveAction = true
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            cancelRecording()
        }
    }

    func cancelRecording() {
        startTask?.cancel()
        startTask = nil
        countdown.hide()

        if let session {
            self.session = nil
            stopTimer()
            interactions.stop()
            Task {
                await session.recorder.stop()
                session.writer.cancel()
            }
        }
        controlBar.hide()
        phase = .idle
        refreshCamera()
    }

    // MARK: - Start

    private func runStart() async {
        do {
            let options = try await ensurePermissions(for: store.options)
            let target = try await resolveTarget(options: options)
            try Task.checkCancellation()

            phase = .starting
            onWillStartCapture?()
            let screen = screen(for: target)
            refreshCamera()

            try await runCountdown(seconds: options.countdownSeconds, on: screen)

            phase = .starting
            controlBar.show(ControlBarView(coordinator: self), on: screen, placement: OverlayPlacement.bottomCenter)
            try await beginCapture(target: target, options: options)

            interactions.start()
            phase = .recording
            startTimer()
        } catch is CancellationError {
            // User cancelled during area selection or countdown; cancelRecording() already reset state.
        } catch {
            cleanUpAfterFailure()
            present(error)
        }
        startTask = nil
    }

    /// Verifies permissions and returns the options actually usable for this recording.
    ///
    /// ScreenCaptureKit is asked directly because `CGPreflightScreenCaptureAccess`
    /// can keep reporting "denied" until relaunch after a fresh grant, which used to
    /// make Velo re-prompt even though access was already given. The system prompt
    /// is shown at most once per launch.
    private func ensurePermissions(for requested: RecordingOptions) async throws -> RecordingOptions {
        guard await Permissions.canCaptureScreen() else {
            if !didRequestScreenAccess {
                didRequestScreenAccess = true
                Permissions.requestScreenRecording()
            }
            throw CoordinatorError.screenRecordingDenied
        }

        var options = requested
        // A missing mic/camera grant shouldn't block recording; just leave that source out.
        if options.microphoneEnabled, !(await Permissions.requestAccess(for: .audio)) {
            options.microphoneEnabled = false
        }
        if options.cameraEnabled, !(await Permissions.requestAccess(for: .video)) {
            options.cameraEnabled = false
        }
        return options
    }

    private func resolveTarget(options: RecordingOptions) async throws -> CaptureTarget {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)

        switch options.mode {
        case .display:
            let id = options.displayID ?? NSScreen.main?.displayID
            guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else {
                throw CoordinatorError.noDisplay
            }
            return .display(display)

        case .window:
            guard let window = content.windows.first(where: { $0.windowID == options.windowID }) else {
                throw CoordinatorError.windowUnavailable
            }
            return .window(window)

        case .area:
            phase = .selectingArea
            guard let selection = await AreaSelector().select() else {
                phase = .idle
                throw CancellationError()
            }
            guard let display = content.displays.first(where: { $0.displayID == selection.displayID }) else {
                throw CoordinatorError.noDisplay
            }
            return .area(display, rect: selection.rect)
        }
    }

    private func runCountdown(seconds: Int, on screen: NSScreen?) async throws {
        guard seconds > 0 else { return }
        defer { countdown.hide() }
        for value in stride(from: seconds, through: 1, by: -1) {
            phase = .countingDown(value)
            countdown.show(
                CountdownView(value: value) { [weak self] in self?.cancelRecording() },
                on: screen,
                placement: OverlayPlacement.center
            )
            try await Task.sleep(for: .seconds(1))
        }
    }

    private func beginCapture(target: CaptureTarget, options: RecordingOptions) async throws {
        // Re-query so the freshly shown control bar is listed and can be excluded.
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let resolved = CaptureSetup.resolve(
            target: target,
            options: options,
            content: content,
            excludedWindowIDs: [controlBar.panel.windowID, countdown.panel.windowID]
        )

        try library.prepare()
        let captureURL = library.newCaptureURL()
        var audioSources: Set<CaptureWriter.AudioSource> = []
        if resolved.configuration.capturesAudio { audioSources.insert(.system) }
        if resolved.configuration.captureMicrophone { audioSources.insert(.microphone) }

        let writer = try CaptureWriter(
            configuration: .init(
                outputURL: captureURL,
                width: resolved.pixelWidth,
                height: resolved.pixelHeight,
                frameRate: options.frameRate,
                codec: options.codec,
                audioSources: audioSources
            ),
            queue: DispatchQueue(label: "app.velo.capture", qos: .userInteractive)
        )
        let recorder = ScreenRecorder(writer: writer)
        recorder.onStreamError = { [weak self] error in
            Task { @MainActor in self?.handleStreamStopped(error) }
        }

        do {
            try await recorder.start(filter: resolved.filter, configuration: resolved.configuration)
            try Task.checkCancellation()
        } catch {
            await recorder.stop()
            writer.cancel()
            throw error
        }
        session = ActiveSession(recorder: recorder, writer: writer, target: target, captureURL: captureURL, showsCursor: options.showsCursor)
    }

    // MARK: - Stop

    private func runStop() async {
        guard let session else { return }
        phase = .finishing
        stopTimer()
        interactions.stop()
        let stopTime = CMClockGetTime(CMClockGetHostTimeClock())

        await session.recorder.stop()
        controlBar.hide()
        self.session = nil

        do {
            let timeline = try await session.writer.finish()
            let outputURL = library.newRecordingURL()
            try await MediaProcessor.finalize(capture: session.captureURL, to: outputURL)
            try? FileManager.default.removeItem(at: session.captureURL)

            let log = InteractionMapper.makeLog(
                from: interactions.clicks,
                cursor: interactions.cursor,
                timeline: timeline,
                captureRect: session.target.globalRect,
                duration: timeline.elapsed(at: stopTime).seconds,
                systemCursorHidden: !session.showsCursor
            )
            try? log.write(to: RecordingLibrary.sidecarURL(for: outputURL))

            phase = .idle
            refreshCamera()
            let size = (try? outputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            onRecordingSaved?(Recording(url: outputURL, createdAt: Date(), fileSize: Int64(size)))
        } catch {
            try? FileManager.default.removeItem(at: session.captureURL)
            phase = .idle
            refreshCamera()
            present(error)
        }
    }

    private func handleStreamStopped(_ error: Error) {
        guard phase.isCapturing else { return }
        // Save what we have rather than losing the recording (e.g. the window was closed).
        Task { await runStop() }
    }

    private func cleanUpAfterFailure() {
        if let session {
            self.session = nil
            Task {
                await session.recorder.stop()
                session.writer.cancel()
            }
        }
        stopTimer()
        interactions.stop()
        controlBar.hide()
        countdown.hide()
        phase = .idle
        refreshCamera()
    }

    // MARK: - Timer

    private func startTimer() {
        elapsed = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard let session else { return }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        elapsed = session.writer.timelineSnapshot().elapsed(at: now).seconds
    }

    // MARK: - Helpers

    private func screen(for target: CaptureTarget) -> NSScreen? {
        if let id = target.displayID { return NSScreen.screen(for: id) }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let cocoaRect = ScreenGeometry.quartzRect(fromCocoa: target.globalRect, primaryScreenHeight: primaryHeight)
        return NSScreen.screens.first { $0.frame.intersects(cocoaRect) } ?? .main
    }

    private func preferredScreen() -> NSScreen? {
        if let id = store.options.displayID, store.options.mode == .display {
            return NSScreen.screen(for: id)
        }
        return .main
    }

    private func present(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Recording failed"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        if case CoordinatorError.screenRecordingDenied = error {
            alert.addButton(withTitle: "Open System Settings")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn {
                Permissions.openSettings(.screenRecording)
            }
            return
        }
        NSApp.activate()
        alert.runModal()
    }
}
