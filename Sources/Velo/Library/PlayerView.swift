import AVFoundation
import SwiftUI

/// SwiftUI wrapper around `NativePlayerView`.
struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        NativePlayerView.make(player: player)
    }

    func updateNSView(_ view: NSView, context: Context) {
        NativePlayerView.update(view, player: player)
    }
}
