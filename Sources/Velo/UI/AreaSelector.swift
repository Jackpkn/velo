import AppKit
import SwiftUI

/// Full-screen overlays that let the user drag out a capture region.
@MainActor
final class AreaSelector {
    struct Selection {
        var displayID: CGDirectDisplayID
        /// Display-local points, top-left origin (what `SCStreamConfiguration.sourceRect` expects).
        var rect: CGRect
    }

    private var panels: [NSPanel] = []
    private var continuation: CheckedContinuation<Selection?, Never>?

    /// Returns `nil` if the user pressed Escape.
    func select() async -> Selection? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            present()
        }
    }

    private func present() {
        NSApp.activate()
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID else { continue }
            let panel = KeyablePanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            let view = AreaSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.onComplete = { [weak self] localRect in
                guard let localRect else { self?.finish(nil); return }
                // AppKit view coords are bottom-left; flip to top-left for ScreenCaptureKit.
                let flipped = CGRect(
                    x: localRect.minX,
                    y: screen.frame.height - localRect.maxY,
                    width: localRect.width,
                    height: localRect.height
                ).integral
                self?.finish(Selection(displayID: displayID, rect: flipped))
            }
            panel.contentView = view
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            if screen == NSScreen.underMouse { panel.makeKey() }
            panels.append(panel)
        }
        NSCursor.crosshair.push()
    }

    private func finish(_ selection: Selection?) {
        NSCursor.pop()
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        continuation?.resume(returning: selection)
        continuation = nil
    }
}

private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class AreaSelectionView: NSView {
    var onComplete: ((CGRect?) -> Void)?
    private var start: NSPoint?
    private var current: NSPoint?
    private static let minimumSide: CGFloat = 40

    private var selection: CGRect? {
        guard let start, let current else { return nil }
        return CGRect(
            x: min(start.x, current.x), y: min(start.y, current.y),
            width: abs(current.x - start.x), height: abs(current.y - start.y)
        )
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        window?.makeFirstResponder(self)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.45).setFill()
        bounds.fill()

        guard let rect = selection else {
            drawHint("Drag to select an area · Esc to cancel", at: CGPoint(x: bounds.midX, y: bounds.midY))
            return
        }
        NSColor.clear.setFill()
        rect.fill(using: .copy)

        let border = NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1))
        border.lineWidth = 2
        NSColor.white.setStroke()
        border.stroke()

        drawHint("\(Int(rect.width)) × \(Int(rect.height))", at: CGPoint(x: rect.midX, y: rect.minY - 22))
    }

    private func drawHint(_ text: String, at center: CGPoint) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.size()
        let pill = CGRect(x: center.x - size.width / 2 - 10, y: center.y - size.height / 2 - 5,
                          width: size.width + 20, height: size.height + 10)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        string.draw(at: CGPoint(x: pill.minX + 10, y: pill.minY + 5))
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        current = start
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        guard let rect = selection, rect.width >= Self.minimumSide, rect.height >= Self.minimumSide else {
            start = nil
            current = nil
            needsDisplay = true
            return
        }
        onComplete?(rect)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onComplete?(nil)
        } else {
            super.keyDown(with: event)
        }
    }
}
