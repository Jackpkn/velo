import AppKit
import SwiftUI

/// Translucent floating speaker teleprompter panel positioned below the notch/menu bar.
/// Excluded from `SCContentFilter` so only the presenter sees the script.
@MainActor
final class TeleprompterController {
    private let panel: OverlayPanel
    private let model = TeleprompterModel()
    private var scrollTimer: Timer?

    var windowID: CGWindowID { panel.windowID }

    init() {
        panel = OverlayPanel(size: CGSize(width: 480, height: 190))
        panel.level = .floating
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.contentView = NSHostingView(rootView: TeleprompterView(model: model))
    }

    func show(text: String, wpm: Int, on screen: NSScreen?) {
        model.scriptText = text
        model.wpm = wpm
        model.scrollOffset = 0
        model.isScrolling = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if let visible = (screen ?? NSScreen.main)?.visibleFrame {
            let x = visible.midX - panel.frame.width / 2
            let y = visible.maxY - panel.frame.height - 16
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
        panel.orderFrontRegardless()
        startTimerIfNeeded()
    }

    func hide() {
        scrollTimer?.invalidate()
        scrollTimer = nil
        model.isScrolling = false
        panel.orderOut(nil)
    }

    private func startTimerIfNeeded() {
        scrollTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        scrollTimer = timer
    }

    private func tick() {
        guard model.isScrolling, !model.scriptText.isEmpty else { return }
        // Approximate ~6 words per line across 440pt width at fontSize ~20pt (~28pt line height).
        let pointsPerSecond = (Double(model.wpm) / 60.0) * (model.fontSize * 1.45 / 5.5)
        model.scrollOffset = min(model.maxScrollOffset, model.scrollOffset + pointsPerSecond / 30.0)
        if model.scrollOffset >= model.maxScrollOffset {
            model.isScrolling = false
        }
    }
}

@MainActor
private final class TeleprompterModel: ObservableObject {
    @Published var scriptText = ""
    @Published var wpm = 135
    @Published var fontSize: Double = 20
    @Published var isScrolling = false
    @Published var scrollOffset: Double = 0
    @Published var maxScrollOffset: Double = 600
}

private struct TeleprompterView: View {
    @ObservedObject var model: TeleprompterModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "text.alignleft")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("Teleprompter")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    model.wpm = max(60, model.wpm - 15)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.plain)

                Text("\(model.wpm) WPM")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Button {
                    model.wpm = min(260, model.wpm + 15)
                } label: {
                    Image(systemName: "plus.circle")
                }
                .buttonStyle(.plain)

                Button {
                    model.scrollOffset = 0
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.plain)
                .help("Restart from top")

                Button {
                    model.isScrolling.toggle()
                } label: {
                    Image(systemName: model.isScrolling ? "pause.fill" : "play.fill")
                }
                .buttonStyle(.plain)
                .help(model.isScrolling ? "Pause scroll" : "Resume scroll")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.white.opacity(0.06))

            GeometryReader { geo in
                let text = model.scriptText.trimmingCharacters(in: .whitespacesAndNewlines)
                Text(text.isEmpty ? "No script set." : text)
                    .font(.system(size: model.fontSize, weight: .medium))
                    .foregroundStyle(.white)
                    .lineSpacing(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(
                        GeometryReader { inner in
                            Color.clear
                                .onAppear {
                                    model.maxScrollOffset = max(0, inner.size.height - geo.size.height + 24)
                                }
                                .onChange(of: inner.size.height) {
                                    model.maxScrollOffset = max(0, inner.size.height - geo.size.height + 24)
                                }
                        }
                    )
                    .offset(y: -model.scrollOffset)
            }
            .clipped()
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.black.opacity(0.82))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(.white.opacity(0.18), lineWidth: 1)
                )
        )
    }
}
