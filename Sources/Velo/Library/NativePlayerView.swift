import AppKit
import AVKit

/// Creates the native AppKit player view (the one QuickTime uses).
///
/// Deliberately kept in a file that does not import SwiftUI: importing AVKit and
/// SwiftUI together pulls in the `_AVKit_SwiftUI` overlay, whose `VideoPlayer`
/// crashed at launch on current macOS. This keeps that overlay out of the app.
enum NativePlayerView {
    static func make(player: AVPlayer) -> NSView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.videoGravity = .resizeAspect
        return view
    }

    static func update(_ view: NSView, player: AVPlayer) {
        guard let playerView = view as? AVPlayerView, playerView.player !== player else { return }
        playerView.player = player
    }
}
