import AppKit
import AVFoundation
import QuartzCore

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
    private(set) var autoFrameEnabled = true
    private(set) var backgroundBlurEnabled = false

    var onHideRequested: (() -> Void)?
    var onToggleAutoFrame: (() -> Void)?
    var onToggleBackgroundBlur: (() -> Void)?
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

    func setAutoFrameEnabled(_ enabled: Bool) {
        autoFrameEnabled = enabled
        bubbleView.setAutoFrameEnabled(enabled)
    }

    func updateFaceFraming(_ observation: FaceFramingObservation?) {
        bubbleView.updateFaceFraming(observation)
    }

    func setBackgroundBlurEnabled(_ enabled: Bool) {
        backgroundBlurEnabled = enabled
        bubbleView.setBackgroundBlurEnabled(enabled)
    }

    func updateBlurredFrame(_ cgImage: CGImage?) {
        bubbleView.updateBlurredFrame(cgImage)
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
        let autoFrame = NSMenuItem(title: "Auto-Frame Face", action: #selector(MenuTarget.invoke(_:)), keyEquivalent: "")
        autoFrame.state = autoFrameEnabled ? .on : .off
        autoFrame.representedObject = MenuTarget { [weak self] in self?.onToggleAutoFrame?() }
        autoFrame.target = autoFrame.representedObject as AnyObject
        menu.addItem(autoFrame)
        let bgBlur = NSMenuItem(title: "Blur Background", action: #selector(MenuTarget.invoke(_:)), keyEquivalent: "")
        bgBlur.state = backgroundBlurEnabled ? .on : .off
        bgBlur.representedObject = MenuTarget { [weak self] in self?.onToggleBackgroundBlur?() }
        bgBlur.target = bgBlur.representedObject as AnyObject
        menu.addItem(bgBlur)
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
    private let blurredLayer = CALayer()
    private let ringLayer = CAShapeLayer()

    private var autoFrameEnabled = true
    private var backgroundBlurEnabled = false
    private var smoothedCenter = CGPoint(x: 0.5, y: 0.5)
    private var smoothedZoom: CGFloat = 1.0
    private var frameAspectRatio: CGFloat = 16.0 / 9.0
    private var lastFaceSeenAt: CFTimeInterval = 0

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

        blurredLayer.contentsGravity = .resizeAspectFill
        blurredLayer.isHidden = true
        blurredLayer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        layer?.addSublayer(blurredLayer)

        ringLayer.fillColor = nil
        ringLayer.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
        ringLayer.lineWidth = 3
        layer?.addSublayer(ringLayer)

        toolTip = "Drag to move · Double-click to resize · Right-click for options"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func setAutoFrameEnabled(_ enabled: Bool) {
        autoFrameEnabled = enabled
        if !enabled {
            smoothedCenter = CGPoint(x: 0.5, y: 0.5)
            smoothedZoom = 1.0
        }
        applyTransform(animated: true)
    }

    func updateFaceFraming(_ observation: FaceFramingObservation?) {
        guard autoFrameEnabled else { return }
        let now = CACurrentMediaTime()
        if let observation {
            frameAspectRatio = max(0.5, observation.aspectRatio)
            lastFaceSeenAt = now
            // Gentle zoom provides vertical & horizontal pan room even for 16:9->1:1 circle crops,
            // pulling back automatically when the user sits close to the lens.
            let targetZoom = max(1.18, min(1.38, 1.38 - max(0, observation.faceWidth - 0.30) * 0.8))
            let alpha: CGFloat = 0.28
            smoothedCenter = CGPoint(
                x: smoothedCenter.x + (observation.center.x - smoothedCenter.x) * alpha,
                y: smoothedCenter.y + (observation.center.y - smoothedCenter.y) * alpha
            )
            smoothedZoom += (targetZoom - smoothedZoom) * 0.22
        } else if (now - lastFaceSeenAt) > 2.0 {
            // Ease back to full uncropped center if nobody has been in frame for a couple seconds.
            smoothedCenter = CGPoint(
                x: smoothedCenter.x + (0.5 - smoothedCenter.x) * 0.15,
                y: smoothedCenter.y + (0.5 - smoothedCenter.y) * 0.15
            )
            smoothedZoom += (1.0 - smoothedZoom) * 0.15
        } else {
            return
        }
        applyTransform(animated: true)
    }

    func setBackgroundBlurEnabled(_ enabled: Bool) {
        backgroundBlurEnabled = enabled
        blurredLayer.isHidden = !enabled
        if !enabled {
            blurredLayer.contents = nil
        }
    }

    func updateBlurredFrame(_ cgImage: CGImage?) {
        guard backgroundBlurEnabled else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        blurredLayer.contents = cgImage
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = bounds.width / 2
        previewLayer.frame = bounds
        blurredLayer.frame = bounds
        ringLayer.frame = bounds
        ringLayer.path = CGPath(ellipseIn: bounds.insetBy(dx: 1.5, dy: 1.5), transform: nil)
        applyTransform(animated: false)
        CATransaction.commit()
    }

    private func applyTransform(animated: Bool) {
        let diameter = min(bounds.width, bounds.height)
        let transform: CGAffineTransform
        if autoFrameEnabled, diameter > 0, smoothedZoom > 1.001 {
            let aspect = max(0.5, frameAspectRatio)
            let renderW = aspect >= 1.0 ? diameter * aspect : diameter
            let renderH = aspect >= 1.0 ? diameter : diameter / aspect
            let dx = (smoothedCenter.x - 0.5) * renderW
            let dy = (smoothedCenter.y - 0.5) * renderH
            let maxTX = max(0, (smoothedZoom * renderW - diameter) / 2)
            let maxTY = max(0, (smoothedZoom * renderH - diameter) / 2)
            let tx = min(maxTX, max(-maxTX, smoothedZoom * dx))
            let ty = min(maxTY, max(-maxTY, -smoothedZoom * dy))
            transform = CGAffineTransform(a: -smoothedZoom, b: 0, c: 0, d: smoothedZoom, tx: tx, ty: ty)
        } else {
            transform = CGAffineTransform(scaleX: -1, y: 1)
        }

        if animated {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.22)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            previewLayer.setAffineTransform(transform)
            blurredLayer.setAffineTransform(transform)
            CATransaction.commit()
        } else {
            previewLayer.setAffineTransform(transform)
            blurredLayer.setAffineTransform(transform)
        }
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
