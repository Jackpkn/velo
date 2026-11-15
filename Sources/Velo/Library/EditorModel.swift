import AppKit
import AVFoundation
import Combine
import VeloCore

/// State of the editor for one recording: playback, edits, live preview.
///
/// Edits live in `settings` (persisted as `<name>.edit.json`). Any change
/// schedules a debounced save and a debounced preview rebuild, so dragging a
/// slider never stalls playback.
@MainActor
final class EditorModel: ObservableObject {
    let recording: Recording
    let player: AVPlayer

    @Published private(set) var duration: Double = 0
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var videoSize: CGSize = .zero
    @Published private(set) var log: InteractionLog?
    @Published private(set) var hasSeparateCameraTrack = false
    @Published private(set) var isScanningSecrets = false

    @Published var settings = EditSettings() {
        didSet {
            guard settings != oldValue, isLoaded else { return }
            scheduleSave()
            schedulePreview()
        }
    }

    /// Zoom selected in the timeline. While set, the preview shows the full
    /// frame with the zoom area outlined so it can be aimed by clicking.
    @Published var selectedZoom: Int? {
        didSet {
            if selectedZoom != nil { selectedAnnotation = nil }
            if selectedZoom != oldValue { schedulePreview() }
        }
    }

    /// Overlay currently selected for dragging/resizing over the video preview.
    @Published var selectedAnnotation: UUID? {
        didSet {
            if selectedAnnotation != nil { selectedZoom = nil }
        }
    }

    /// Extra overlays contributed by features like captions.
    var captionOverlays: [CaptionOverlay] = [] {
        didSet { schedulePreview() }
    }

    private var isLoaded = false
    private var timeObserver: Any?
    private var saveTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var cachedTrack: (smoothing: Double, track: CursorTrack)?
    private var cachedCustomBackdrop: (path: String, image: CIImage)?
    private var activeTimelinePlan = EditTimelinePlan(segments: [])
    private var activeCompositionKey = ""

    init(recording: Recording) {
        self.recording = recording
        player = AVPlayer(url: recording.url)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1.0 / 30, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.handleTick(time.seconds) }
        }
        Task { await load() }
    }

    func invalidate() {
        previewTask?.cancel()
        saveTask?.cancel()
        flushSave()
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
    }

    private func load() async {
        let asset = AVURLAsset(url: recording.url)
        guard let time = try? await asset.load(.duration), time.isNumeric else { return }
        duration = time.seconds
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let size = try? await track.load(.naturalSize) {
            videoSize = size
        }

        var log = try? InteractionLog.read(from: recording.sidecarURL)
        log?.duration = duration // plan against the real file length
        self.log = log
        hasSeparateCameraTrack = FileManager.default.fileExists(
            atPath: RecordingLibrary.cameraURL(for: recording.url).path
        )

        settings = (try? EditSettings.read(from: EditSettings.sidecarURL(for: recording.url))) ?? EditSettings(log: log)
        activeTimelinePlan = KeptSegmentPlanner.plan(sourceDuration: duration, settings: settings)
        isLoaded = true
        schedulePreview(immediately: true)
    }

    // MARK: - Trim

    var trim: TrimRange {
        get {
            var range = TrimRange(duration: duration)
            if let end = settings.trimEnd { range.setEnd(end) }
            if let start = settings.trimStart { range.setStart(start) }
            return range
        }
        set {
            settings.trimStart = newValue.start > 0.001 ? newValue.start : nil
            settings.trimEnd = newValue.end < duration - 0.001 ? newValue.end : nil
        }
    }

    // MARK: - Zoom

    var autoZoomSegments: [ZoomSegment] {
        guard let log else { return [] }
        return ZoomPlanner.plan(events: log.events, duration: duration, settings: settings.zoom)
    }

    var zoomSegments: [ZoomSegment] { settings.zoomSegments ?? autoZoomSegments }
    var isZoomCustomized: Bool { settings.zoomSegments != nil }

    private func editZooms(_ edit: (inout ZoomTrackEditor) -> Void) {
        var editor = ZoomTrackEditor(segments: zoomSegments, duration: duration, transition: settings.zoom.transition)
        edit(&editor)
        settings.zoomSegments = editor.segments
        settings.zoomEnabled = true
    }

    func addZoom(at time: Double? = nil) {
        let t = time ?? currentTime
        // Aim at where the pointer was, which is usually what the viewer should see.
        let focus = cursorTrack?.position(at: t) ?? (0.5, 0.5)
        var added: Int?
        editZooms { added = $0.add(at: t, x: focus.x, y: focus.y) }
        selectedZoom = added
    }

    func removeSelectedZoom() {
        guard let index = selectedZoom else { return }
        editZooms { $0.remove(at: index) }
        selectedZoom = nil
    }

    func moveZoom(_ index: Int, toStart start: Double) { editZooms { $0.move(index, toStart: start) } }
    func resizeZoom(_ index: Int, start: Double? = nil, end: Double? = nil) { editZooms { $0.resize(index, start: start, end: end) } }

    func aimSelectedZoom(x: Double, y: Double) {
        guard let index = selectedZoom else { return }
        editZooms { $0.setFocus(index, x: x, y: y) }
    }

    func resetZoomsToAuto() {
        selectedZoom = nil
        settings.zoomSegments = nil
    }

    /// Zoom state of the selected segment at full magnification (for the aim overlay).
    var selectedZoomState: ZoomState? {
        guard let index = selectedZoom, zoomSegments.indices.contains(index),
              let focus = zoomSegments[index].focuses.first else { return nil }
        return ZoomState(scale: settings.zoom.scale, focusX: focus.x, focusY: focus.y)
    }

    // MARK: - Annotations

    var selectedAnnotationItem: AnnotationOverlay? {
        guard let id = selectedAnnotation else { return nil }
        return settings.annotations.first { $0.id == id }
    }

    func addAnnotation(_ kind: AnnotationOverlay.Kind) {
        let start = max(0, min(currentTime, max(0, duration - 0.5)))
        let end = min(max(start + 3.0, min(duration, start + 0.5)), max(duration, start + 0.5))
        let overlay: AnnotationOverlay
        switch kind {
        case .box:
            overlay = AnnotationOverlay(
                kind: .box, start: start, end: end,
                x: 0.34, y: 0.34, width: 0.32, height: 0.24,
                color: RGBAColor(red: 1.0, green: 0.23, blue: 0.19)
            )
        case .arrow:
            overlay = AnnotationOverlay(
                kind: .arrow, start: start, end: end,
                x: 0.35, y: 0.62, width: 0.56, height: 0.42,
                color: RGBAColor(red: 1.0, green: 0.80, blue: 0.0)
            )
        case .text:
            overlay = AnnotationOverlay(
                kind: .text, start: start, end: end,
                x: 0.50, y: 0.22, text: "Step 1",
                color: RGBAColor(red: 0.04, green: 0.52, blue: 1.0)
            )
        case .blur:
            overlay = AnnotationOverlay(
                kind: .blur, start: start, end: end,
                x: 0.34, y: 0.38, width: 0.32, height: 0.14,
                color: RGBAColor(red: 0.55, green: 0.55, blue: 0.58)
            )
        }
        settings.annotations.append(overlay)
        selectedAnnotation = overlay.id
    }

    func updateAnnotation(_ id: UUID, _ mutate: (inout AnnotationOverlay) -> Void) {
        guard let index = settings.annotations.firstIndex(where: { $0.id == id }) else { return }
        var copy = settings.annotations[index]
        mutate(&copy)
        settings.annotations[index] = copy
    }

    func removeAnnotation(_ id: UUID) {
        settings.annotations.removeAll { $0.id == id }
        if selectedAnnotation == id { selectedAnnotation = nil }
    }

    // MARK: - Cuts, Speed & Silences

    var timelinePlan: EditTimelinePlan {
        KeptSegmentPlanner.plan(sourceDuration: duration, settings: settings)
    }

    var editedDuration: Double {
        timelinePlan.totalEditedDuration
    }

    func addCut(start: Double, end: Double) {
        let clampedStart = max(0, min(start, duration))
        let clampedEnd = max(clampedStart, min(end, duration))
        guard clampedEnd - clampedStart >= 0.08 else { return }
        settings.cutRanges.append(CutRange(start: clampedStart, end: clampedEnd))
    }

    func removeCut(_ id: UUID) {
        settings.cutRanges.removeAll { $0.id == id }
    }

    func clearCuts() {
        settings.cutRanges.removeAll()
    }

    func addSpeedSegment(start: Double, end: Double, rate: Double = 2.0) {
        let s = max(0, min(start, duration))
        let e = max(s, min(end, duration))
        guard e - s >= 0.25 else { return }
        settings.speedSegments.append(SpeedSegment(start: s, end: e, rate: rate))
    }

    func removeSpeedSegment(_ id: UUID) {
        settings.speedSegments.removeAll { $0.id == id }
    }

    func autoDetectSpeedups(transcript: Transcript?) {
        let suggestions = SpeedPlanner.suggestIdleSpeedups(
            duration: duration,
            events: log?.events ?? [],
            transcript: transcript
        )
        settings.speedSegments = suggestions
    }

    func autoDetectSilences(transcript: Transcript?) async -> Int {
        let cuts: [CutRange]
        if let transcript, !transcript.words.isEmpty {
            cuts = AudioSilenceDetector.detectSilences(in: transcript)
        } else {
            cuts = (try? await AudioSilenceDetector.detectWaveformSilences(in: recording.url)) ?? []
        }
        guard !cuts.isEmpty else { return 0 }
        settings.cutRanges = cuts
        return cuts.count
    }

    // MARK: - Chapters & Auto-Blur PII

    var effectiveChapters: [ChapterMarker] {
        (settings.chapters ?? log?.chapters ?? []).sorted { $0.time < $1.time }
    }

    func addChapter(at time: Double? = nil, title: String? = nil) {
        let t = max(0, min(time ?? currentTime, duration))
        var list = effectiveChapters
        let label = (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? "Chapter \(list.count + 1)"
        list.append(ChapterMarker(time: t, title: label))
        settings.chapters = list.sorted { $0.time < $1.time }
    }

    func updateChapter(_ id: UUID, title: String) {
        var list = effectiveChapters
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        list[idx].title = title
        settings.chapters = list
    }

    func removeChapter(_ id: UUID) {
        var list = effectiveChapters
        list.removeAll { $0.id == id }
        settings.chapters = list
    }

    func generateAutoChapters(transcript: Transcript?) -> Int {
        let generated = RecordingTitleGenerator.buildChapters(log: log, transcript: transcript)
        settings.chapters = generated
        return generated.count
    }

    func scanAndBlurSecrets() async -> Int {
        guard !isScanningSecrets, !recording.isAudioOnly else { return 0 }
        isScanningSecrets = true
        defer { isScanningSecrets = false }

        guard let result = try? await PIIScanService.scanForSecrets(in: recording.url),
              !result.overlays.isEmpty else {
            return 0
        }
        settings.annotations.append(contentsOf: result.overlays)
        return result.overlays.count
    }

    // MARK: - Render plan

    var hasCursorPath: Bool { !(log?.cursor.isEmpty ?? true) }

    private var cursorTrack: CursorTrack? {
        guard let log, !log.cursor.isEmpty else { return nil }
        let smoothing = settings.cursor.smoothing
        if let cachedTrack, cachedTrack.smoothing == smoothing { return cachedTrack.track }
        let track = CursorTrack(samples: log.cursor, smoothing: smoothing)
        cachedTrack = (smoothing, track)
        return track
    }

    /// - Parameter forPreview: omits zoom while a segment is being aimed.
    func makePlan(forPreview: Bool = false, using timelineOverride: EditTimelinePlan? = nil) -> RenderPlan {
        let map = timelineOverride ?? (forPreview ? activeTimelinePlan : timelinePlan)
        let remappedLog = log.map { map.remap(log: $0) }
        let editedLen = max(0, map.totalEditedDuration)

        var plan = RenderPlan()
        plan.captureWidthPoints = remappedLog?.captureWidth ?? 0
        plan.aspectRatio = settings.aspectRatio
        if settings.aspectRatio != .original && videoSize.width > 0 && videoSize.height > 0 {
            plan.outputSize = settings.aspectRatio.outputSize(for: videoSize)
        }
        plan.cameraLayer = settings.cameraLayer
        plan.hasSeparateCameraTrack = hasSeparateCameraTrack && settings.cameraLayer.layout != .hidden

        let aiming = forPreview && selectedZoom != nil
        let plannedZooms: [ZoomSegment]
        if let custom = settings.zoomSegments {
            plannedZooms = map.remap(zoomSegments: custom)
        } else if let remappedLog {
            plannedZooms = ZoomPlanner.plan(events: remappedLog.events, duration: editedLen, settings: settings.zoom)
        } else {
            plannedZooms = []
        }
        if settings.zoomEnabled, !aiming, !plannedZooms.isEmpty {
            plan.zoom = ZoomTimeline(settings: settings.zoom, segments: plannedZooms)
        }

        plan.background = settings.background
        if settings.background.enabled, let path = settings.background.customImagePath {
            plan.customBackdropImage = loadCustomBackdrop(path: path)
        }
        if settings.cursor.renderCursor, let samples = remappedLog?.cursor, !samples.isEmpty,
           let image = CursorImageProvider.arrow {
            let smoothing = settings.cursor.smoothing
            if let cachedTrack, cachedTrack.smoothing == smoothing, map.isIdentity(forSourceDuration: duration) {
                plan.cursorTrack = cachedTrack.track
            } else {
                plan.cursorTrack = CursorTrack(samples: samples, smoothing: smoothing)
            }
            plan.cursorImage = image
            plan.cursorScale = settings.cursor.size
        }
        plan.cursorMotionBlur = settings.cursor.motionBlur
        if settings.cursor.highlightClicks, let remappedLog {
            plan.clicks = remappedLog.events
        }
        if settings.cursor.showKeystrokes, let remappedLog {
            plan.keystrokes = remappedLog.keystrokes
        }
        if settings.captions.burnIn {
            // Re-time captions onto the edited timeline when cuts/speed are active.
            if !map.isIdentity(forSourceDuration: duration),
               let transcript = try? Transcript.read(from: Transcript.sidecarURL(for: recording.url)) {
                let rawCues = CaptionBuilder().cues(for: transcript)
                let remappedCues = map.remap(captions: rawCues)
                let targetSize = plan.outputSize ?? videoSize
                let style = settings.captions
                plan.captions = remappedCues.compactMap { cue in
                    CaptionRenderer.image(lines: cue.lines, frameSize: targetSize, style: style)
                        .map { CaptionOverlay(start: cue.start, end: cue.end, image: $0) }
                }
            } else {
                plan.captions = captionOverlays
            }
        }
        plan.annotations = map.remap(annotations: settings.annotations)
        return plan
    }

    private func loadCustomBackdrop(path: String) -> CIImage? {
        if let cachedCustomBackdrop, cachedCustomBackdrop.path == path {
            return cachedCustomBackdrop.image
        }
        guard let image = CIImage(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        cachedCustomBackdrop = (path, image)
        return image
    }

    /// Whether exporting would produce something different from the original.
    var hasEdits: Bool {
        let timelineChanged = !(timelinePlan.isIdentity(forSourceDuration: duration))
        let audioChanged = settings.audio.isActive
        let cameraChanged = hasSeparateCameraTrack && settings.cameraLayer.layout != .hidden
        return recording.isAudioOnly
            ? (timelineChanged || audioChanged)
            : (!makePlan().isIdentity || timelineChanged || audioChanged || cameraChanged)
    }

    // MARK: - Preview & persistence

    private var compositionSignature: String {
        let cuts = settings.cutRanges.map { "\($0.start):\($0.end)" }.joined(separator: ",")
        let speeds = settings.speedSegments.map { "\($0.start):\($0.end):\($0.rate)" }.joined(separator: ",")
        return "\(settings.trimStart ?? -1)|\(settings.trimEnd ?? -1)|\(cuts)|\(speeds)|\(settings.globalSpeed)|\(settings.cameraLayer.layout.rawValue)|\(settings.audio.autoDuckSystemAudio)"
    }

    private func schedulePreview(immediately: Bool = false) {
        previewTask?.cancel()
        previewTask = Task {
            if !immediately {
                try? await Task.sleep(for: .milliseconds(120))
            }
            guard !Task.isCancelled else { return }

            let sig = compositionSignature
            if sig != activeCompositionKey || player.currentItem == nil {
                guard let prepared = try? await RenderPipeline.prepareComposition(for: recording.url, settings: settings),
                      !Task.isCancelled else { return }
                let wasPlaying = player.rate != 0
                let targetSourceTime = currentTime
                activeTimelinePlan = prepared.timelinePlan
                activeCompositionKey = sig

                let item = AVPlayerItem(asset: prepared.asset)
                item.audioMix = prepared.audioMix
                let plan = makePlan(forPreview: true, using: prepared.timelinePlan)
                if !plan.isIdentity || prepared.cameraTrackID != nil {
                    item.videoComposition = try? await RenderPipeline.videoComposition(
                        for: prepared.asset,
                        plan: plan,
                        mainTrackID: prepared.mainTrackID,
                        cameraTrackID: prepared.cameraTrackID
                    )
                }
                player.replaceCurrentItem(with: item)
                let editedSeek = prepared.timelinePlan.boundaryEditedTime(forSource: targetSourceTime)
                await player.seek(to: CMTime(seconds: editedSeek, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                if wasPlaying { player.play() }
                return
            }

            guard let item = player.currentItem else { return }
            let plan = makePlan(forPreview: true, using: activeTimelinePlan)
            let camActive = hasSeparateCameraTrack && settings.cameraLayer.layout != .hidden
            if plan.isIdentity && !camActive {
                item.videoComposition = nil
            } else {
                let preparedTracks = (try? await item.asset.loadTracks(withMediaType: .video)) ?? []
                let mainID = preparedTracks.first?.trackID
                let camID = camActive && preparedTracks.count > 1 ? preparedTracks[1].trackID : nil
                guard let composition = try? await RenderPipeline.videoComposition(
                    for: item.asset,
                    plan: plan,
                    mainTrackID: mainID,
                    cameraTrackID: camID
                ), !Task.isCancelled else { return }
                item.videoComposition = composition
            }
            if !isPlaying { seek(to: currentTime) }
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            flushSave()
        }
    }

    private func flushSave() {
        guard isLoaded else { return }
        try? settings.write(to: EditSettings.sidecarURL(for: recording.url))
    }

    // MARK: - Playback

    private func handleTick(_ seconds: Double) {
        let playing = player.rate != 0
        if playing != isPlaying { isPlaying = playing }
        guard seconds.isFinite else { return }

        if activeTimelinePlan.isEmpty {
            currentTime = seconds
            let range = trim
            if !range.isFullRange, playing, seconds >= range.end {
                player.pause()
                seek(to: range.start)
            }
        } else {
            currentTime = activeTimelinePlan.sourceTime(forEdited: seconds)
            if playing, seconds >= activeTimelinePlan.totalEditedDuration - 0.03 {
                player.pause()
                seek(to: trim.start)
            }
        }
    }

    func seek(to seconds: Double) {
        currentTime = seconds
        let seekSeconds = activeTimelinePlan.isEmpty
            ? seconds
            : activeTimelinePlan.boundaryEditedTime(forSource: seconds)
        player.seek(to: CMTime(seconds: seekSeconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func togglePlayback() {
        if player.rate != 0 {
            player.pause()
            return
        }
        let range = trim
        if currentTime < range.start || currentTime >= range.end - 0.05 {
            seek(to: range.start)
        }
        selectedZoom = nil
        selectedAnnotation = nil
        player.play()
    }
}

/// The system arrow, prepared for the compositor.
@MainActor
enum CursorImageProvider {
    static let arrow: CursorImage? = {
        let cursor = NSCursor.arrow
        let image = cursor.image
        guard image.size.height > 0 else { return nil }
        // Ask for a large rect so we get the sharpest representation available.
        var rect = CGRect(origin: .zero, size: CGSize(width: image.size.width * 4, height: image.size.height * 4))
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        let scale = CGFloat(cgImage.height) / image.size.height
        return CursorImage(
            image: CIImage(cgImage: cgImage),
            hotspot: CGPoint(x: cursor.hotSpot.x * scale, y: cursor.hotSpot.y * scale),
            pointHeight: image.size.height
        )
    }()
}
