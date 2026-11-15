import AppKit
import AVFoundation

enum BubbleSize: CGFloat, CaseIterable {
    case small = 140
    case medium = 220
    case large = 320

    var title: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }

    var next: BubbleSize {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

/// Circular, draggable webcam overlay.
@MainActor
final class CameraBubbleController {
    private let panel: OverlayPanel
    private let bubbleView: CameraBubbleView
    private var hasBeenPositioned = false
    private(set) var size: BubbleSize = .medium

    var onHideRequested: (() -> Void)?
    var isVisible: Bool { panel.isVisible }
    var windowID: CGWindowID { panel.windowID }

    init(session: AVCaptureSession) {
        panel = OverlayPanel(size: CGSize(width: BubbleSize.medium.rawValue, height: BubbleSize.medium.rawValue))
        panel.level = .statusBar
        panel.hasShadow = true
        bubbleView = CameraBubbleView(session: session)
        panel.contentView = bubbleView

        bubbleView.onCycleSize = { [weak self] in self?.setSize(self?.size.next ?? .medium) }
        bubbleView.menuProvider = { [weak self] in self?.makeMenu() }
    }

    func show(on screen: NSScreen?) {
        if !hasBeenPositioned, let screen = screen ?? .main {
            let visible = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: visible.minX + 32, y: visible.minY + 32))
            hasBeenPositioned = true
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }

    func setSize(_ newSize: BubbleSize) {
        size = newSize
        // Keep the bottom-left corner anchored so the bubble doesn't jump.
        var frame = panel.frame
        frame.size = CGSize(width: newSize.rawValue, height: newSize.rawValue)
        panel.setFrame(frame, display: true, animate: true)
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        for option in BubbleSize.allCases {
            let item = NSMenuItem(title: option.title, action: #selector(MenuTarget.invoke(_:)), keyEquivalent: "")
            item.state = option == size ? .on : .off
            item.representedObject = MenuTarget { [weak self] in self?.setSize(option) }
            item.target = item.representedObject as AnyObject
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let hide = NSMenuItem(title: "Hide Camera", action: #selector(MenuTarget.invoke(_:)), keyEquivalent: "")
        hide.representedObject = MenuTarget { [weak self] in self?.onHideRequested?() }
        hide.target = hide.representedObject as AnyObject
        menu.addItem(hide)
        return menu
    }
}

/// Bridges NSMenuItem target/action to a closure.
final class MenuTarget: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func invoke(_ sender: Any?) { action() }
}

private final class CameraBubbleView: NSView {
    private let previewLayer: AVCaptureVideoPreviewLayer
    private let ringLayer = CAShapeLayer()

    var onCycleSize: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    init(session: AVCaptureSession) {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        layer = CALayer()
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.cgColor

        previewLayer.videoGravity = .resizeAspectFill
        // Mirror like every video-call app so movement feels natural.
        previewLayer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        layer?.addSublayer(previewLayer)

        ringLayer.fillColor = nil
        ringLayer.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
        ringLayer.lineWidth = 3
        layer?.addSublayer(ringLayer)

        toolTip = "Drag to move · Double-click to resize · Right-click for options"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = bounds.width / 2
        previewLayer.frame = bounds
        ringLayer.frame = bounds
        ringLayer.path = CGPath(ellipseIn: bounds.insetBy(dx: 1.5, dy: 1.5), transform: nil)
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onCycleSize?()
        } else {
            window?.performDrag(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
