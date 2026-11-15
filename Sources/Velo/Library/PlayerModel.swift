import AVFoundation
import Combine
import VeloCore

/// Wraps AVPlayer for the library detail view and keeps playback inside the trim range.
@MainActor
final class PlayerModel: ObservableObject {
    let player: AVPlayer
    @Published private(set) var duration: Double = 0
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var isPlaying = false
    @Published var trim = TrimRange(duration: 0)

    private var timeObserver: Any?

    init(url: URL) {
        player = AVPlayer(url: url)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.05, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.handleTick(time.seconds) }
        }
        Task { await loadDuration(url: url) }
    }

    func invalidate() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
    }

    private func loadDuration(url: URL) async {
        guard let time = try? await AVURLAsset(url: url).load(.duration), time.isNumeric else { return }
        duration = time.seconds
        trim = TrimRange(duration: time.seconds)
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
