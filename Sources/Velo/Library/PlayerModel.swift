import AVFoundation
import Combine
import VeloCore

/// Wraps AVPlayer for the library detail view: keeps playback inside the trim
/// range and previews auto-zoom live via a video composition.
@MainActor
final class PlayerModel: ObservableObject {
    let player: AVPlayer
    @Published private(set) var duration: Double = 0
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var isPlaying = false
    @Published var trim = TrimRange(duration: 0)

    /// Clicks recorded with this video (nil for videos without a sidecar).
    @Published private(set) var interactionLog: InteractionLog?
    @Published var autoZoom = false { didSet { if autoZoom != oldValue { applyZoom() } } }
    @Published var zoomScale = ZoomSettings().scale { didSet { if zoomScale != oldValue { applyZoom() } } }

    private var timeObserver: Any?
    private var zoomTask: Task<Void, Never>?

    init(recording: Recording) {
        player = AVPlayer(url: recording.url)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.05, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.handleTick(time.seconds) }
        }
        Task { await load(recording) }
    }

    var clickCount: Int { interactionLog?.events.count ?? 0 }
    var canAutoZoom: Bool { clickCount > 0 }

    /// Zoom plan for the whole clip at the current settings, or nil when auto-zoom is off.
    var zoomTimeline: ZoomTimeline? {
        guard autoZoom, let interactionLog else { return nil }
        let timeline = ZoomTimeline(log: interactionLog, settings: ZoomSettings(scale: zoomScale))
        return timeline.isEmpty ? nil : timeline
    }

    func invalidate() {
        zoomTask?.cancel()
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
    }

    private func load(_ recording: Recording) async {
        guard let time = try? await AVURLAsset(url: recording.url).load(.duration), time.isNumeric else { return }
        duration = time.seconds
        trim = TrimRange(duration: time.seconds)

        if var log = try? InteractionLog.read(from: recording.sidecarURL) {
            log.duration = time.seconds // plan against the real file length
            interactionLog = log
            autoZoom = !log.events.isEmpty // on by default when there's something to zoom to
        }
    }

    private func applyZoom() {
        zoomTask?.cancel()
        guard let item = player.currentItem else { return }
        guard let timeline = zoomTimeline else {
            item.videoComposition = nil
            return
        }
        zoomTask = Task {
            var plan = RenderPlan()
            plan.zoom = timeline
            guard let composition = try? await RenderPipeline.videoComposition(for: item.asset, plan: plan),
                  !Task.isCancelled else { return }
            item.videoComposition = composition
        }
    }

    private func handleTick(_ seconds: Double) {
        let playing = player.rate != 0
        if playing != isPlaying { isPlaying = playing }
        guard seconds.isFinite else { return }
        currentTime = seconds
        // Preview what the trimmed clip will look like.
        if !trim.isFullRange, player.rate != 0, seconds >= trim.end {
            player.pause()
            seek(to: trim.start)
        }
    }

    func seek(to seconds: Double) {
        currentTime = seconds
        player.seek(
            to: CMTime(seconds: seconds, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    func togglePlayback() {
        if player.rate != 0 {
            player.pause()
            return
        }
        if currentTime < trim.start || currentTime >= trim.end - 0.05 {
            seek(to: trim.start)
        }
        player.play()
    }
}
