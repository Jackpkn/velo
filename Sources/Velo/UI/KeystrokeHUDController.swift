import AppKit
import SwiftUI

/// Excluded translucent floating pill showing live pressed shortcuts while recording.
@MainActor
final class KeystrokeHUDController {
    private let panel: OverlayPanel
    private let model = KeystrokeHUDModel()
    private var dismissTask: Task<Void, Never>?

    var windowID: CGWindowID { panel.windowID }

    init() {
        panel = OverlayPanel(size: CGSize(width: 280, height: 52))
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hasShadow = true
        panel.contentView = NSHostingView(rootView: KeystrokeHUDView(model: model))
    }

    func flash(_ label: String, on screen: NSScreen?) {
        model.label = label
        position(on: screen)
        panel.orderFrontRegardless()

        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.25))
            guard !Task.isCancelled else { return }
            self?.panel.orderOut(nil)
        }
    }

    func hide() {
        dismissTask?.cancel()
        dismissTask = nil
        panel.orderOut(nil)
    }

    private func position(on screen: NSScreen?) {
        let target = screen ?? NSScreen.main
        guard let visible = target?.visibleFrame else { return }
        let x = visible.midX - panel.frame.width / 2
        let y = visible.minY + 92
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

@MainActor
private final class KeystrokeHUDModel: ObservableObject {
    @Published var label = ""
}

private struct KeystrokeHUDView: View {
    @ObservedObject var model: KeystrokeHUDModel

    var body: some View {
        HStack {
            Spacer()
            if !model.label.isEmpty {
                Text(model.label)
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.black.opacity(0.78))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(.white.opacity(0.22), lineWidth: 1)
                            )
                    )
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
