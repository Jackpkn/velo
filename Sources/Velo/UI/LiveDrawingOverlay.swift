import AppKit
import SwiftUI
import VeloCore

/// Tools available for live annotation on screen while recording.
enum LiveDrawTool: String, CaseIterable, Identifiable {
    case pen = "Pen"
    case arrow = "Arrow"
    case box = "Box"
    case highlighter = "Highlighter"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .pen: "scribble"
        case .arrow: "arrow.up.right"
        case .box: "rectangle"
        case .highlighter: "highlighter"
        }
    }
}

struct LiveStroke {
    var tool: LiveDrawTool
    var color: NSColor
    var points: [CGPoint]
    var createdAt: Date? // non-nil when fade-out is enabled
}

@MainActor
final class LiveDrawingModel: ObservableObject {
    @Published var isDrawingMode = false
    @Published var tool: LiveDrawTool = .pen
    @Published var colorIndex: Int = 0
    @Published var fadeStrokes = false
    @Published var strokeCount: Int = 0

    static let palette: [(name: String, color: NSColor)] = [
        ("Red", NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1)),
        ("Yellow", NSColor(srgbRed: 1.0, green: 0.80, blue: 0.0, alpha: 1)),
        ("Blue", NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1)),
        ("Green", NSColor(srgbRed: 0.19, green: 0.82, blue: 0.35, alpha: 1)),
        ("White", .white),
    ]

    var currentColor: NSColor { Self.palette[colorIndex].color }
    fileprivate var onUndo: (() -> Void)?
    fileprivate var onClear: (() -> Void)?
    var onExitDrawing: (() -> Void)?

    func undo() { onUndo?() }
    func clear() { onClear?() }
}

/// Transparent full-screen overlay that stays pinned above apps so anything drawn
/// appears live on screen and inside Full Screen / Area recordings.
@MainActor
final class LiveDrawingController {
    let model = LiveDrawingModel()
    private let panel: OverlayPanel
    private let canvasView: DrawingCanvasNSView
    private var fadeTimer: Timer?
    private var keyMonitor: Any?

    var windowID: CGWindowID { panel.windowID }
    var isVisible: Bool { panel.isVisible }
    var protectedScreenRects: () -> [CGRect] {
        get { canvasView.protectedScreenRects }
        set { canvasView.protectedScreenRects = newValue }
    }

    init() {
        panel = OverlayPanel(size: CGSize(width: 800, height: 600), level: .floating)
        panel.isMovableByWindowBackground = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true

        canvasView = DrawingCanvasNSView(model: model)
        panel.contentView = canvasView

        model.onUndo = { [weak self] in self?.canvasView.undo() }
        model.onClear = { [weak self] in self?.canvasView.clear() }
    }

    func show(on screen: NSScreen?) {
        let frame = (screen ?? NSScreen.main)?.frame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        panel.setFrame(frame, display: true)
        canvasView.frame = CGRect(origin: .zero, size: frame.size)
        model.isDrawingMode = false
        panel.ignoresMouseEvents = true
        canvasView.needsDisplay = true
        canvasView.displayIfNeeded()
        panel.orderFrontRegardless()
        startFadeLoop()
    }

    func setDrawingEnabled(_ enabled: Bool) {
        model.isDrawingMode = enabled
        panel.ignoresMouseEvents = !enabled
        canvasView.needsDisplay = true
        panel.invalidateCursorRects(for: canvasView)
        if enabled {
            installKeyMonitor()
            panel.orderFrontRegardless()
            panel.makeFirstResponder(canvasView)
            panel.makeKey()
        } else {
            removeKeyMonitor()
            if panel.isKeyWindow { panel.resignKey() }
        }
    }

    func hide() {
        removeKeyMonitor()
        stopFadeLoop()
        model.isDrawingMode = false
        panel.ignoresMouseEvents = true
        canvasView.clear()
        panel.orderOut(nil)
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.model.isDrawingMode else { return event }
            if event.keyCode == 53 { // Escape
                self.model.onExitDrawing?()
                return nil
            }
            if event.modifierFlags.contains(.command),
               event.charactersIgnoringModifiers?.lowercased() == "z" {
                self.canvasView.undo()
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func startFadeLoop() {
        stopFadeLoop()
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.canvasView.pruneExpiredStrokes() }
        }
    }

    private func stopFadeLoop() {
        fadeTimer?.invalidate()
        fadeTimer = nil
    }
}

/// CoreGraphics canvas backing the live drawing overlay.
@MainActor
private final class DrawingCanvasNSView: NSView {
    private let model: LiveDrawingModel
    private var strokes: [LiveStroke] = []
    private var activeStroke: LiveStroke?
    var protectedScreenRects: () -> [CGRect] = { [] }
    private static let fadeLifetime: TimeInterval = 3.5

    init(model: LiveDrawingModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { model.isDrawingMode }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        if model.isDrawingMode {
            addCursorRect(bounds, cursor: .crosshair)
        }
    }

    override func keyDown(with event: NSEvent) {
        guard model.isDrawingMode else { super.keyDown(with: event); return }
        if event.keyCode == 53 { // Escape
            model.onExitDrawing?()
            return
        }
        if event.modifierFlags.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "z" {
            undo()
            return
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard model.isDrawingMode else { super.mouseDown(with: event); return }
        if isOverToolbar(event.locationInWindow) { return }
        let p = convert(event.locationInWindow, from: nil)
        activeStroke = LiveStroke(tool: model.tool, color: model.currentColor, points: [p], createdAt: nil)
        needsDisplay = true
    }

    override func rightMouseDown(with event: NSEvent) {
        if model.isDrawingMode {
            model.onExitDrawing?()
        } else {
            super.rightMouseDown(with: event)
        }
    }

    private func isOverToolbar(_ locationInWindow: CGPoint) -> Bool {
        guard let window else { return false }
        let screenPoint = window.convertPoint(toScreen: locationInWindow)
        return protectedScreenRects().contains { $0.insetBy(dx: -6, dy: -6).contains(screenPoint) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard var active = activeStroke else { return }
        let p = convert(event.locationInWindow, from: nil)
        switch active.tool {
        case .pen, .highlighter:
            if let last = active.points.last, hypot(p.x - last.x, p.y - last.y) < 1.5 { return }
            active.points.append(p)
        case .arrow, .box:
            if active.points.count <= 1 {
                active.points.append(p)
            } else {
                active.points[1] = p
            }
        }
        activeStroke = active
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard var active = activeStroke else { return }
        activeStroke = nil
        if active.points.count >= 2 || active.tool == .pen || active.tool == .highlighter {
            if model.fadeStrokes {
                active.createdAt = Date()
            }
            strokes.append(active)
            model.strokeCount = strokes.count
        }
        needsDisplay = true
    }

    func undo() {
        guard !strokes.isEmpty else { return }
        strokes.removeLast()
        model.strokeCount = strokes.count
        needsDisplay = true
    }

    func clear() {
        strokes.removeAll()
        activeStroke = nil
        model.strokeCount = 0
        needsDisplay = true
    }

    func pruneExpiredStrokes() {
        let now = Date()
        var changed = false
        strokes.removeAll { stroke in
            guard let createdAt = stroke.createdAt else { return false }
            let expired = now.timeIntervalSince(createdAt) >= Self.fadeLifetime
            if expired { changed = true }
            return expired
        }
        if changed {
            model.strokeCount = strokes.count
        }
        if changed || strokes.contains(where: { $0.createdAt != nil }) {
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        if model.isDrawingMode {
            // Paint a near-invisible alpha wash (~2/255) so macOS WindowServer sends
            // mouse events across the entire screen to this borderless transparent panel,
            // plus a subtle accent frame so Draw Mode is immediately obvious.
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.008).cgColor)
            ctx.fill(bounds)

            ctx.saveGState()
            ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor)
            ctx.setLineWidth(3)
            ctx.setLineDash(phase: 0, lengths: [8, 6])
            ctx.stroke(bounds.insetBy(dx: 5, dy: 5))
            ctx.restoreGState()
        }

        let now = Date()

        for stroke in strokes {
            let alpha: CGFloat
            if let createdAt = stroke.createdAt {
                let age = now.timeIntervalSince(createdAt)
                let t = max(0, min(1, 1 - max(0, age - 1.5) / (Self.fadeLifetime - 1.5)))
                alpha = CGFloat(t)
            } else {
                alpha = 1
            }
            draw(stroke, alpha: alpha, in: ctx)
        }
        if let activeStroke {
            draw(activeStroke, alpha: 1, in: ctx)
        }
    }

    private func draw(_ stroke: LiveStroke, alpha: CGFloat, in ctx: CGContext) {
        guard !stroke.points.isEmpty, alpha > 0.01 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }

        let baseAlpha: CGFloat = stroke.tool == .highlighter ? 0.38 : 1.0
        ctx.setStrokeColor(stroke.color.withAlphaComponent(baseAlpha * alpha).cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch stroke.tool {
        case .pen, .highlighter:
            ctx.setLineWidth(stroke.tool == .highlighter ? 18 : 4.5)
            ctx.move(to: stroke.points[0])
            if stroke.points.count == 1 {
                ctx.addLine(to: CGPoint(x: stroke.points[0].x + 0.5, y: stroke.points[0].y + 0.5))
            } else {
                for p in stroke.points.dropFirst() {
                    ctx.addLine(to: p)
                }
            }
            ctx.strokePath()

        case .box:
            guard stroke.points.count >= 2 else { return }
            let a = stroke.points[0], b = stroke.points[1]
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            ctx.setLineWidth(4.5)
            let path = CGPath(roundedRect: rect, cornerWidth: 8, cornerHeight: 8, transform: nil)
            ctx.addPath(path)
            ctx.strokePath()

        case .arrow:
            guard stroke.points.count >= 2 else { return }
            let start = stroke.points[0], end = stroke.points[1]
            let dx = end.x - start.x, dy = end.y - start.y
            let length = hypot(dx, dy)
            guard length > 4 else { return }
            ctx.setLineWidth(4.5)
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.strokePath()

            let headLength = min(20, max(12, length * 0.25))
            let angle = atan2(dy, dx)
            let spread: CGFloat = .pi / 7
            let p1 = CGPoint(x: end.x - headLength * cos(angle - spread), y: end.y - headLength * sin(angle - spread))
            let p2 = CGPoint(x: end.x - headLength * cos(angle + spread), y: end.y - headLength * sin(angle + spread))
            ctx.move(to: p1)
            ctx.addLine(to: end)
            ctx.addLine(to: p2)
            ctx.strokePath()
        }
    }
}

/// Compact floating toolbar shown while Draw Mode is active on the control bar.
struct DrawingToolbarView: View {
    @ObservedObject var model: LiveDrawingModel
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(LiveDrawTool.allCases) { item in
                Button {
                    model.tool = item
                } label: {
                    Image(systemName: item.symbolName)
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(model.tool == item ? Color.accentColor.opacity(0.28) : .clear,
                                    in: RoundedRectangle(cornerRadius: 6))
                }
                .help(item.rawValue)
            }

            Divider().frame(height: 18)

            HStack(spacing: 5) {
                ForEach(Array(LiveDrawingModel.palette.enumerated()), id: \.offset) { idx, entry in
                    Button {
                        model.colorIndex = idx
                    } label: {
                        Circle()
                            .fill(Color(nsColor: entry.color))
                            .frame(width: 14, height: 14)
                            .overlay(Circle().strokeBorder(model.colorIndex == idx ? Color.white : .black.opacity(0.25),
                                                          lineWidth: model.colorIndex == idx ? 2 : 1))
                            .padding(2)
                            .contentShape(Circle())
                    }
                    .help(entry.name)
                }
            }

            Divider().frame(height: 18)

            Button {
                model.fadeStrokes.toggle()
            } label: {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(model.fadeStrokes ? Color.accentColor : .secondary)
                    .frame(width: 26, height: 26)
                    .background(model.fadeStrokes ? Color.accentColor.opacity(0.2) : .clear,
                                in: RoundedRectangle(cornerRadius: 6))
            }
            .help(model.fadeStrokes ? "Laser fade: on (strokes fade out)" : "Laser fade: off (strokes stay)")

            Button(action: model.undo) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
            }
            .disabled(model.strokeCount == 0)
            .help("Undo last stroke")

            Button(action: model.clear) {
                Image(systemName: "eraser")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
            }
            .disabled(model.strokeCount == 0)
            .help("Clear all drawings")

            Button(action: onDone) {
                Label("Cursor", systemImage: "cursorarrow")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.accentColor, in: Capsule())
            }
            .help("Back to normal cursor (Esc or Right-Click)")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.001), in: Capsule())
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.15)))
        .contentShape(Capsule())
        .fixedSize()
    }
}
