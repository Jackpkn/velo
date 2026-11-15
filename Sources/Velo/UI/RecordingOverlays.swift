import AppKit
import SwiftUI
import VeloCore

/// Floating pill shown while recording: timer, pause/resume, draw, stop, discard.
struct ControlBarView: View {
    @ObservedObject var coordinator: RecordingCoordinator
    @ObservedObject var drawing: LiveDrawingModel

    var body: some View {
        HStack(spacing: 10) {
            Button(action: coordinator.stopRecording) {
                Image(systemName: "stop.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(.red))
            }
            .help("Stop and save (⌥⇧R)")

            Text(DurationFormatter.string(seconds: coordinator.elapsed))
                .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(coordinator.phase == .paused ? .secondary : .primary)
                .frame(minWidth: 46)

            Divider().frame(height: 20)

            iconButton(
                coordinator.phase == .paused ? "play.fill" : "pause.fill",
                help: coordinator.phase == .paused ? "Resume (⌥⇧P)" : "Pause (⌥⇧P)",
                action: coordinator.togglePause
            )

            if coordinator.canDrawOnScreen {
                Button(action: coordinator.toggleDrawing) {
                    Image(systemName: drawing.isDrawingMode ? "pencil.circle.fill" : "pencil")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(drawing.isDrawingMode ? Color.accentColor : .primary)
                        .frame(width: 28, height: 28)
                        .background(drawing.isDrawingMode ? Color.accentColor.opacity(0.22) : .clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .help(drawing.isDrawingMode ? "Finish drawing (Esc)" : "Draw on screen while recording")
            }

            iconButton(
                "bookmark",
                help: coordinator.liveChapterCount > 0
                    ? "Mark chapter (\(coordinator.liveChapterCount) added)"
                    : "Mark chapter bookmark",
                action: coordinator.markChapter
            )
            .keyboardShortcut("m", modifiers: [.command])

            iconButton(
                "gobackward.10",
                help: coordinator.liveCutCount > 0
                    ? "Cut last 10s mistake (\(coordinator.liveCutCount) marked)"
                    : "Mark last 10 seconds to cut when editing",
                action: coordinator.markCutLast10Seconds
            )

            iconButton("trash", help: "Discard recording", action: coordinator.confirmCancel)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.001), in: Capsule())
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.15)))
        .contentShape(Capsule())
        .disabled(coordinator.phase == .finishing || coordinator.phase == .starting)
        .fixedSize()
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .help(help)
    }
}

/// Large 3-2-1 shown before capture starts. Click to cancel.
struct CountdownView: View {
    let value: Int
    let onCancel: () -> Void

    var body: some View {
        Text("\(value)")
            .font(.system(size: 96, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .contentTransition(.numericText(countsDown: true))
            .frame(width: 180, height: 180)
            .background(Circle().fill(.black.opacity(0.65)))
            .onTapGesture(perform: onCancel)
            .help("Click to cancel")
            .animation(.snappy, value: value)
    }
}

@MainActor
final class OverlayController<Content: View> {
    let panel: OverlayPanel

    init(size: CGSize, level: NSWindow.Level = .floating) {
        panel = OverlayPanel(size: size, level: level)
    }

    func show(_ content: Content, on screen: NSScreen?, placement: (CGRect, CGSize) -> CGPoint) {
        panel.setSwiftUIContent(content)
        panel.layoutIfNeeded()
        if let screen = screen ?? .main {
            let fitted = panel.contentView?.fittingSize ?? .zero
            let size = (fitted.width > 0 && fitted.height > 0) ? fitted : panel.frame.size
            panel.setContentSize(size)
            panel.setFrameOrigin(placement(screen.visibleFrame, size))
        }
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }
}

enum OverlayPlacement {
    static func bottomCenter(_ frame: CGRect, _ size: CGSize) -> CGPoint {
        CGPoint(x: frame.midX - size.width / 2, y: frame.minY + 28)
    }

    static func center(_ frame: CGRect, _ size: CGSize) -> CGPoint {
        CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2)
    }
}

/// Click-through perimeter border showing which display, window, or area is currently being recorded.
/// Excluded from captures automatically because Velo hides its own UI except the camera bubble and drawing canvas.
@MainActor
final class RecordingFrameController {
    private let panel: OverlayPanel
    private let frameView = RecordingFrameView()
    private var trackedWindowID: CGWindowID?
    private var trackedOutset: CGFloat = 0

    init() {
        panel = OverlayPanel(size: CGSize(width: 200, height: 200), level: .floating)
        panel.isMovableByWindowBackground = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.contentView = frameView
    }

    func show(for target: CaptureTarget) {
        guard target.recordsScreen else {
            hide()
            return
        }
        switch target {
        case .display:
            trackedWindowID = nil
            trackedOutset = 0
            frameView.cornerRadius = 0
            frameView.lineWidth = 4
            apply(quartzRect: target.globalRect, outset: 0)
        case .area:
            trackedWindowID = nil
            trackedOutset = 3
            frameView.cornerRadius = 6
            frameView.lineWidth = 3
            apply(quartzRect: target.globalRect, outset: 3)
        case .window(let window):
            trackedWindowID = window.windowID
            trackedOutset = 3
            frameView.cornerRadius = 10
            frameView.lineWidth = 3
            apply(quartzRect: target.globalRect, outset: 3)
        case .camera, .audio:
            hide()
            return
        }
        panel.orderFrontRegardless()
    }

    func updateIfNeeded() {
        guard let windowID = trackedWindowID,
              let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
              let info = list.first,
              let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: boundsDict) else { return }
        apply(quartzRect: rect, outset: trackedOutset)
    }

    func hide() {
        trackedWindowID = nil
        panel.orderOut(nil)
    }

    private func apply(quartzRect: CGRect, outset: CGFloat) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let cocoaRect = ScreenGeometry.quartzRect(fromCocoa: quartzRect, primaryScreenHeight: primaryHeight)
        let frame = cocoaRect.insetBy(dx: -outset, dy: -outset)
        guard frame.width > 0, frame.height > 0 else { return }
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
            frameView.frame = CGRect(origin: .zero, size: frame.size)
            frameView.needsDisplay = true
        }
    }
}

@MainActor
private final class RecordingFrameView: NSView {
    var cornerRadius: CGFloat = 0
    var lineWidth: CGFloat = 3

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        let inset = lineWidth / 2
        let strokeRect = bounds.insetBy(dx: inset, dy: inset)
        guard strokeRect.width > 0, strokeRect.height > 0 else { return }

        ctx.setStrokeColor(NSColor.systemRed.withAlphaComponent(0.85).cgColor)
        ctx.setLineWidth(lineWidth)
        if cornerRadius > 0 {
            ctx.addPath(CGPath(roundedRect: strokeRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
            ctx.strokePath()
        } else {
            ctx.stroke(strokeRect)
        }
    }
}
