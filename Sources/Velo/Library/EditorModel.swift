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

        settings = (try? EditSettings.read(from: EditSettings.sidecarURL(for: recording.url))) ?? EditSettings(log: log)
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
    func makePlan(forPreview: Bool = false) -> RenderPlan {
        var plan = RenderPlan()
        plan.captureWidthPoints = log?.captureWidth ?? 0

        let aiming = forPreview && selectedZoom != nil
        if settings.zoomEnabled, !aiming, !zoomSegments.isEmpty {
            plan.zoom = ZoomTimeline(settings: settings.zoom, segments: zoomSegments)
        }
        plan.background = settings.background
        if settings.background.enabled, let path = settings.background.customImagePath {
            plan.customBackdropImage = loadCustomBackdrop(path: path)
        }
        if settings.cursor.renderCursor, let track = cursorTrack, let image = CursorImageProvider.arrow {
            plan.cursorTrack = track
            plan.cursorImage = image
            plan.cursorScale = settings.cursor.size
        }
        if settings.cursor.highlightClicks, let log {
            plan.clicks = log.events
        }
        if settings.captions.burnIn {
            plan.captions = captionOverlays
        }
        plan.annotations = settings.annotations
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
        recording.isAudioOnly ? !trim.isFullRange : (!makePlan().isIdentity || !trim.isFullRange)
    }

    // MARK: - Preview & persistence

    private func schedulePreview(immediately: Bool = false) {
        previewTask?.cancel()
        previewTask = Task {
            if !immediately {
                try? await Task.sleep(for: .milliseconds(120))
            }
            guard !Task.isCancelled, let item = player.currentItem else { return }
            let plan = makePlan(forPreview: true)
            if plan.isIdentity {
                item.videoComposition = nil
            } else {
                guard let composition = try? await RenderPipeline.videoComposition(for: item.asset, plan: plan),
                      !Task.isCancelled else { return }
                item.videoComposition = composition
            }
            // A paused player keeps showing the stale frame until it's asked again.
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
        currentTime = seconds
        let range = trim
        if !range.isFullRange, playing, seconds >= range.end {
            player.pause()
            seek(to: range.start)
        }
    }

    func seek(to seconds: Double) {
        currentTime = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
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
