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
