import AppKit
import SwiftUI

/// Borderless, always-on-top panel used for Velo's floating UI (control bar,
/// camera bubble, countdown). It never steals focus from the app being recorded.
final class OverlayPanel: NSPanel {
    init(size: CGSize, level: NSWindow.Level = .floating) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.level = level
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    var windowID: CGWindowID { CGWindowID(windowNumber) }

    func setSwiftUIContent<Content: View>(_ view: Content) {
        let hosting = FirstMouseHostingView(rootView: view)
        contentView = hosting
    }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension NSScreen {
    /// Screen currently under the mouse pointer, falling back to the main screen.
    static var underMouse: NSScreen? {
        let location = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(location, $0.frame, false) } ?? main
    }
}
