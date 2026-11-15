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
        case cameraDenied
        case noAudioSource
        case noDisplay
        case windowUnavailable

        var errorDescription: String? {
            switch self {
            case .screenRecordingDenied:
                "Turn on Velo in System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen Velo.\n\nIf Velo is already switched on, select it, remove it with the – button, and add it again. An entry left over from an older build no longer matches."
            case .cameraDenied:
                "Velo needs Camera access for camera recordings. Allow it in System Settings → Privacy & Security → Camera."
            case .noAudioSource:
                "Turn on the microphone or system audio to make an audio recording (and check Microphone access in System Settings)."
            case .noDisplay:
                "No display is available to record."
            case .windowUnavailable:
                "The selected window is no longer available. Pick another window and try again."
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var canDrawOnScreen = false
    @Published private(set) var liveChapterCount = 0
    @Published private(set) var liveCutCount = 0

    /// Called after a recording has been saved.
    var onRecordingSaved: ((Recording) -> Void)?
    /// Called right before capture starts so the app can hide setup UI.
    var onWillStartCapture: (() -> Void)?

    private let store: OptionsStore
    private let library: RecordingLibrary
    private let camera = CameraController()
    private let bubble: CameraBubbleController
    private let drawing = LiveDrawingController()
    private let recordingFrame = RecordingFrameController()
    private let keystrokeHUD = KeystrokeHUDController()
    private let teleprompter = TeleprompterController()
    private let controlBar = OverlayController<ControlBarView>(
        size: CGSize(width: 310, height: 46),
        level: .statusBar
    )
    private let drawingToolbar = OverlayController<DrawingToolbarView>(
        size: CGSize(width: 360, height: 40),
        level: .statusBar
    )
    private let countdown = OverlayController<CountdownView>(size: CGSize(width: 180, height: 180), level: .screenSaver)
    private let interactions = InteractionRecorder()

    private var startTask: Task<Void, Never>?
    private var timer: Timer?
    private var session: ActiveSession?
    private var isPreviewingCamera = false
    private var didRequestScreenAccess = false

    private struct ActiveSession {
        enum Source {
            case screen(ScreenRecorder)
            case camera
        }
        var source: Source
        var writer: CaptureWriter
        var cameraWriter: CaptureWriter?
        var target: CaptureTarget
        var captureURL: URL
        var cameraCaptureURL: URL?
        var showsCursor: Bool
        /// Clock the samples are stamped with; pauses and stop must use it too.
        var clock: CMClock
        var now: CMTime { CMClockGetTime(clock) }
    }

    /// Stops whichever device is feeding the session's writer.
    private func stopSource(of session: ActiveSession) async {
        switch session.source {
        case .screen(let recorder):
            await recorder.stop()
            if session.cameraWriter != nil {
                await camera.stopRecording()
            }
        case .camera: await camera.stopRecording()
        }
    }

    init(store: OptionsStore, library: RecordingLibrary) {
        self.store = store
        self.library = library
        bubble = CameraBubbleController(session: camera.session)
        bubble.onHideRequested = { [weak self] in
            self?.store.options.cameraEnabled = false
            self?.refreshCamera()
        }
        bubble.onToggleAutoFrame = { [weak self] in
            self?.store.options.autoFrameCamera.toggle()
            self?.refreshCamera()
        }
        bubble.onToggleBackgroundBlur = { [weak self] in
            self?.store.options.cameraBackgroundBlur.toggle()
            self?.refreshCamera()
        }
        camera.onFaceObservation = { [weak self] observation in
            Task { @MainActor in
                self?.bubble.updateFaceFraming(observation)
            }
        }
        camera.onBlurredPreviewFrame = { [weak self] cgImage in
            Task { @MainActor in
                self?.bubble.updateBlurredFrame(cgImage)
            }
        }
        interactions.onKeystroke = { [weak self] label, _ in
            guard let self, self.store.options.showKeystrokes else { return }
            self.keystrokeHUD.flash(label, on: self.preferredScreen())
        }
        drawing.model.onExitDrawing = { [weak self] in
            guard let self, self.drawing.model.isDrawingMode else { return }
            self.toggleDrawing()
        }
        drawing.protectedScreenRects = { [weak self] in
            guard let self else { return [] }
            var rects: [CGRect] = []
            if self.controlBar.panel.isVisible { rects.append(self.controlBar.panel.frame) }
            if self.drawingToolbar.panel.isVisible { rects.append(self.drawingToolbar.panel.frame) }
            return rects
        }
        drawingToolbar.panel.isMovableByWindowBackground = false
    }

    // MARK: - Camera preview

    /// Shows the bubble while the recorder window is open so the user can frame themselves.
    func setCameraPreview(active: Bool) {
        isPreviewingCamera = active
        refreshCamera()
    }

    func refreshCamera() {
        let mode = store.options.mode
        let autoFrame = store.options.autoFrameCamera
        let blurBg = store.options.cameraBackgroundBlur
        camera.setAutoFrame(autoFrame)
        camera.setBackgroundBlur(blurBg)
        bubble.setAutoFrameEnabled(autoFrame)
        bubble.setBackgroundBlurEnabled(blurBg)
        // Camera mode always previews; screen modes only with the bubble enabled; audio never.
        let usesCamera = mode == .camera || (mode.capturesScreen && store.options.cameraEnabled)
        let wanted = usesCamera && (isPreviewingCamera || phase != .idle)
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
            let t = session.now
            session.writer.pause(at: t)
            session.cameraWriter?.pause(at: t)
            phase = .paused
        case .paused:
            let t = session.now
            session.writer.resume(at: t)
            session.cameraWriter?.resume(at: t)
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
                await stopSource(of: session)
                session.writer.cancel()
                session.cameraWriter?.cancel()
                if let camURL = session.cameraCaptureURL {
                    try? FileManager.default.removeItem(at: camURL)
                }
            }
        }
        controlBar.hide()
        drawingToolbar.hide()
        drawing.hide()
        recordingFrame.hide()
        keystrokeHUD.hide()
        teleprompter.hide()
        canDrawOnScreen = false
        liveChapterCount = 0
        liveCutCount = 0
        phase = .idle
        refreshCamera()
    }

    func markChapter() {
        guard phase.isCapturing else { return }
        interactions.markChapter()
        liveChapterCount = interactions.chapters.count
    }

    func markCutLast10Seconds() {
        guard phase.isCapturing else { return }
        interactions.markCutLastSeconds(10)
        liveCutCount = interactions.cutMarkers.count
    }

    func toggleDrawing() {
        guard canDrawOnScreen else { return }
        let enable = !drawing.model.isDrawingMode
        drawing.setDrawingEnabled(enable)
        controlBar.panel.isMovableByWindowBackground = !enable
        if enable {
            let anchor = controlBar.panel.frame
            let targetScreen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? .main
            drawingToolbar.show(
                DrawingToolbarView(model: drawing.model) { [weak self] in self?.toggleDrawing() },
                on: targetScreen
            ) { frame, size in
                let aboveY = anchor.maxY + 10
                let belowY = anchor.minY - size.height - 10
                let y = aboveY + size.height <= frame.maxY - 12 ? aboveY : max(frame.minY + 12, belowY)
                return CGPoint(
                    x: min(max(anchor.midX - size.width / 2, frame.minX + 12), frame.maxX - size.width - 12),
                    y: y
                )
            }
            controlBar.panel.orderFrontRegardless()
        } else {
            drawingToolbar.hide()
        }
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
            liveChapterCount = 0
            liveCutCount = 0
            canDrawOnScreen = target.supportsOverlayWindows
            if target.recordsScreen {
                recordingFrame.show(for: target)
            }
            if target.supportsOverlayWindows {
                drawing.show(on: screen)
            }
            if options.teleprompterEnabled && !options.teleprompterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                teleprompter.show(text: options.teleprompterText, wpm: options.teleprompterWPM, on: screen)
            }
            controlBar.panel.isMovableByWindowBackground = true
            controlBar.show(
                ControlBarView(coordinator: self, drawing: drawing.model),
                on: screen,
                placement: OverlayPlacement.bottomCenter
            )
            try await beginCapture(target: target, options: options)

            interactions.captureUIElements = options.captureUIElements
            interactions.recordKeystrokes = target.recordsScreen || options.showKeystrokes
            if target.recordsScreen { interactions.start() }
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
        var options = requested

        // Camera recordings don't touch the screen; everything else (including
        // system audio) goes through ScreenCaptureKit.
        let needsScreen = options.mode != .camera
        if needsScreen, !(await Permissions.canCaptureScreen()) {
            if !didRequestScreenAccess {
                didRequestScreenAccess = true
                Permissions.requestScreenRecording()
            }
            throw CoordinatorError.screenRecordingDenied
        }

        // A missing mic/camera grant shouldn't block recording; just leave that source out…
        if options.microphoneEnabled, !(await Permissions.requestAccess(for: .audio)) {
            options.microphoneEnabled = false
        }
        let wantsCamera = options.mode == .camera || (options.mode.capturesScreen && options.cameraEnabled)
        if wantsCamera, !(await Permissions.requestAccess(for: .video)) {
            options.cameraEnabled = false
            // …unless it's the whole point of the recording.
            if options.mode == .camera { throw CoordinatorError.cameraDenied }
        }
        if options.mode == .audio, !options.microphoneEnabled, !options.systemAudioEnabled {
            throw CoordinatorError.noAudioSource
        }
        if options.mode == .camera { options.systemAudioEnabled = false }
        return options
    }

    private func resolveTarget(options: RecordingOptions) async throws -> CaptureTarget {
        if options.mode == .camera { return .camera }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)

        switch options.mode {
        case .camera:
            return .camera

        case .audio:
            guard let display = content.displays.first(where: { $0.displayID == NSScreen.main?.displayID })
                    ?? content.displays.first else { throw CoordinatorError.noDisplay }
            return .audio(display)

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
        try library.prepare()
        if case .camera = target {
            try await beginCameraCapture(options: options)
        } else {
            try await beginScreenCapture(target: target, options: options)
        }
    }

    private func makeWriterQueue() -> DispatchQueue {
        DispatchQueue(label: "app.velo.capture", qos: .userInteractive)
    }

    private func beginScreenCapture(target: CaptureTarget, options: RecordingOptions) async throws {
        var keep: Set<CGWindowID> = []
        // When recording the camera as a separate editable layer, keep the live bubble
        // visible to the presenter while excluding it from the raw screen capture.
        if bubble.isVisible && !(options.cameraEnabled && options.separateCameraTrack) {
            keep.insert(bubble.windowID)
        }
        if drawing.isVisible { keep.insert(drawing.windowID) }
        // Poll briefly so newly ordered overlay windows (such as LiveDrawingOverlay)
        // appear in SCShareableContent before SCContentFilter resolves exceptions.
        let content = try await shareableContentWaiting(for: keep)
        let resolved = CaptureSetup.resolve(target: target, options: options, content: content, keptWindowIDs: keep)

        let captureURL = library.newCaptureURL()
        var audioSources: Set<CaptureWriter.AudioSource> = []
        if resolved.configuration.capturesAudio { audioSources.insert(.system) }
        if resolved.configuration.captureMicrophone { audioSources.insert(.microphone) }

        let configuration: CaptureWriter.Configuration = resolved.capturesVideo
            ? .init(outputURL: captureURL, width: resolved.pixelWidth, height: resolved.pixelHeight,
                    frameRate: options.frameRate, codec: options.codec, audioSources: audioSources)
            : .audioOnly(outputURL: captureURL, audioSources: audioSources)
        let writer = try CaptureWriter(configuration: configuration, queue: makeWriterQueue())

        var camWriter: CaptureWriter?
        var camCaptureURL: URL?
        if resolved.capturesVideo, options.cameraEnabled, options.separateCameraTrack {
            if let camDims = try? await camera.prepareForRecording(deviceID: options.cameraID) {
                let rawCamURL = library.newCaptureURL()
                let camConfig = CaptureWriter.Configuration(
                    outputURL: rawCamURL,
                    width: Int(camDims.width),
                    height: Int(camDims.height),
                    frameRate: 30,
                    codec: options.codec,
                    audioSources: []
                )
                if let cw = try? CaptureWriter(configuration: camConfig, queue: makeWriterQueue()) {
                    do {
                        try await camera.startRecording(to: cw, microphoneID: nil, includeMicrophone: false)
                        camWriter = cw
                        camCaptureURL = rawCamURL
                    } catch {
                        await camera.stopRecording()
                        cw.cancel()
                        try? FileManager.default.removeItem(at: rawCamURL)
                    }
                }
            }
        }

        let recorder = ScreenRecorder(writer: writer)
        recorder.onStreamError = { [weak self] error in
            Task { @MainActor in self?.handleStreamStopped(error) }
        }

        do {
            try await recorder.start(filter: resolved.filter, configuration: resolved.configuration,
                                     capturesVideo: resolved.capturesVideo)
            try Task.checkCancellation()
        } catch {
            await recorder.stop()
            writer.cancel()
            if let camWriter {
                await camera.stopRecording()
                camWriter.cancel()
            }
            if let camCaptureURL { try? FileManager.default.removeItem(at: camCaptureURL) }
            throw error
        }
        session = ActiveSession(
            source: .screen(recorder), writer: writer, cameraWriter: camWriter,
            target: target, captureURL: captureURL, cameraCaptureURL: camCaptureURL,
            showsCursor: options.showsCursor, clock: CMClockGetHostTimeClock()
        )
    }

    private func shareableContentWaiting(for requiredWindowIDs: Set<CGWindowID>) async throws -> SCShareableContent {
        var content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard !requiredWindowIDs.isEmpty else { return content }
        for _ in 0..<20 {
            try Task.checkCancellation()
            let listedIDs = Set(content.windows.map(\.windowID))
            if requiredWindowIDs.isSubset(of: listedIDs) { break }
            try await Task.sleep(for: .milliseconds(25))
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        }
        return content
    }

    private func beginCameraCapture(options: RecordingOptions) async throws {
        let dimensions = try await camera.prepareForRecording(deviceID: options.cameraID)
        let captureURL = library.newCaptureURL()
        let writer = try CaptureWriter(
            configuration: .init(
                outputURL: captureURL,
                width: Int(dimensions.width), height: Int(dimensions.height),
                frameRate: 30, codec: options.codec,
                audioSources: options.microphoneEnabled ? [.microphone] : []
            ),
            queue: makeWriterQueue()
        )
        do {
            try await camera.startRecording(to: writer, microphoneID: options.microphoneID,
                                            includeMicrophone: options.microphoneEnabled)
            try Task.checkCancellation()
        } catch {
            await camera.stopRecording()
            writer.cancel()
            throw error
        }
        session = ActiveSession(
            source: .camera, writer: writer, target: .camera, captureURL: captureURL,
            showsCursor: true, clock: camera.clock
        )
    }

    // MARK: - Stop

    private func runStop() async {
        guard let session else { return }
        phase = .finishing
        stopTimer()
        interactions.stop()
        let stopTime = session.now

        await stopSource(of: session)
        controlBar.hide()
        drawingToolbar.hide()
        drawing.hide()
        recordingFrame.hide()
        keystrokeHUD.hide()
        teleprompter.hide()
        canDrawOnScreen = false
        liveChapterCount = 0
        liveCutCount = 0
        self.session = nil

        do {
            let timeline = try await session.writer.finish(at: stopTime)
            if let camWriter = session.cameraWriter {
                _ = try? await camWriter.finish(at: stopTime)
            }
            let isAudio: Bool
            if case .audio = session.target { isAudio = true } else { isAudio = false }
            let outputURL = library.newRecordingURL(pathExtension: isAudio ? "m4a" : "mp4")
            try await MediaProcessor.finalize(capture: session.captureURL, to: outputURL)
            try? FileManager.default.removeItem(at: session.captureURL)

            if let camCaptureURL = session.cameraCaptureURL {
                let camOutputURL = RecordingLibrary.cameraURL(for: outputURL)
                try? await MediaProcessor.finalize(capture: camCaptureURL, to: camOutputURL)
                try? FileManager.default.removeItem(at: camCaptureURL)
            }

            let recordingDuration = timeline.elapsed(at: stopTime).seconds
            var savedLog: InteractionLog?
            if session.target.recordsScreen {
                let log = InteractionMapper.makeLog(
                    from: interactions.clicks,
                    cursor: interactions.cursor,
                    contexts: interactions.contexts,
                    keystrokes: interactions.keystrokes,
                    chapters: interactions.chapters,
                    timeline: timeline,
                    captureRect: session.target.globalRect,
                    duration: recordingDuration,
                    systemCursorHidden: !session.showsCursor
                )
                try? log.write(to: RecordingLibrary.sidecarURL(for: outputURL))
                savedLog = log
            }

            // Persist initial non-destructive edits if the user marked mistakes, chapters, or live keystrokes.
            let mistakeCuts: [CutRange] = interactions.cutMarkers.compactMap { marker in
                guard let endTime = timeline.outputTime(for: marker.end)?.seconds else { return nil }
                let rawStart = timeline.outputTime(for: marker.start)?.seconds ?? max(0, endTime - 10)
                let startTime = max(0, min(rawStart, endTime - 0.25))
                return CutRange(start: startTime, end: min(recordingDuration, endTime))
            }
            if !mistakeCuts.isEmpty || !(savedLog?.chapters.isEmpty ?? true) || store.options.showKeystrokes {
                var initialEdit = EditSettings(log: savedLog)
                initialEdit.cutRanges = mistakeCuts
                if store.options.showKeystrokes {
                    initialEdit.cursor.showKeystrokes = true
                }
                try? initialEdit.write(to: EditSettings.sidecarURL(for: outputURL))
            }

            phase = .idle
            refreshCamera()
            let size = (try? outputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            onRecordingSaved?(Recording(url: outputURL, createdAt: Date(), fileSize: Int64(size)))
        } catch {
            try? FileManager.default.removeItem(at: session.captureURL)
            if let camCaptureURL = session.cameraCaptureURL {
                try? FileManager.default.removeItem(at: camCaptureURL)
            }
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
                await stopSource(of: session)
                session.writer.cancel()
                session.cameraWriter?.cancel()
                if let camCaptureURL = session.cameraCaptureURL {
                    try? FileManager.default.removeItem(at: camCaptureURL)
                }
            }
        }
        stopTimer()
        interactions.stop()
        controlBar.hide()
        drawingToolbar.hide()
        drawing.hide()
        recordingFrame.hide()
        keystrokeHUD.hide()
        teleprompter.hide()
        canDrawOnScreen = false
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
        elapsed = session.writer.timelineSnapshot().elapsed(at: session.now).seconds
        recordingFrame.updateIfNeeded()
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
