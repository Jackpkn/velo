import CoreImage
import CoreText
import Foundation

/// A cursor bitmap plus the point within it that marks the pointer's tip.
public struct CursorImage: @unchecked Sendable {
    public let image: CIImage
    /// Tip location in image pixels, top-left origin.
    public let hotspot: CGPoint
    /// Natural on-screen height in points (e.g. ~24 for the arrow).
    public let pointHeight: Double

    public init(image: CIImage, hotspot: CGPoint, pointHeight: Double) {
        self.image = image
        self.hotspot = hotspot
        self.pointHeight = pointHeight
    }
}

/// A pre-rendered caption bitmap shown during `start..<end`.
public struct CaptionOverlay: @unchecked Sendable {
    public let start: Double
    public let end: Double
    public let image: CIImage

    public init(start: Double, end: Double, image: CIImage) {
        self.start = start
        self.end = end
        self.image = image
    }
}

/// Everything needed to render one edited frame. Built once, then queried per frame
/// from Core Image's render threads (all members are immutable).
public struct RenderPlan: @unchecked Sendable {
    public var zoom: ZoomTimeline?
    public var background = BackdropStyle()
    public var customBackdropImage: CIImage?
    public var cursorTrack: CursorTrack?
    public var cursorImage: CursorImage?
    public var cursorScale = 1.0
    public var cursorMotionBlur = false
    /// Clicks to highlight; empty disables highlights.
    public var clicks: [InteractionEvent] = []
    public var keystrokes: [KeystrokeEvent] = []
    public var captions: [CaptionOverlay] = []
    public var annotations: [AnnotationOverlay] = []
    public var aspectRatio: AspectRatioPreset = .original
    public var outputSize: CGSize?
    public var cameraLayer = CameraLayerStyle()
    public var hasSeparateCameraTrack = false
    /// Width of the captured region in points, used to size cursor/pulses like on screen.
    public var captureWidthPoints = 0.0

    public init() {}

    /// True when rendering would return the source unchanged (lets export take the fast path).
    public var isIdentity: Bool {
        (zoom?.isEmpty ?? true)
            && !background.isVisible
            && clicks.isEmpty
            && keystrokes.isEmpty
            && captions.isEmpty
            && annotations.isEmpty
            && aspectRatio == .original
            && !hasSeparateCameraTrack
            && (cursorTrack == nil || cursorImage == nil)
    }
}

/// Renders an edited frame: blur redactions → annotations → cursor & click pulses → zoom/reframe → background frame → camera layer → keystrokes → captions.
public enum Compositor {
    static let pulseDuration = 0.5

    public static func render(
        _ source: CIImage,
        at time: Double,
        plan: RenderPlan,
        cameraImage: CIImage? = nil
    ) -> CIImage {
        let extent = source.extent
        let targetSize = plan.outputSize ?? (plan.aspectRatio != .original ? plan.aspectRatio.outputSize(for: extent.size) : extent.size)
        guard extent.width > 0, extent.height > 0 else { return source }
        if plan.isIdentity && cameraImage == nil { return source }

        let size = extent.size
        let frame = CGRect(origin: .zero, size: size)
        let outSize = targetSize.width > 0 && targetSize.height > 0 ? targetSize : size
        let outFrame = CGRect(origin: .zero, size: outSize)

        var content = source.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        // Pixels per on-screen point, so overlays look as big as they did live.
        let ppp = plan.captureWidthPoints > 0 ? size.width / plan.captureWidthPoints : 2

        content = applyBlurAnnotations(on: content, at: time, plan: plan, frame: frame)
        content = drawGraphicAnnotations(on: content, at: time, plan: plan, size: size, ppp: ppp)
        content = drawClickPulses(on: content, at: time, plan: plan, size: size, ppp: ppp)
        content = drawCursor(on: content, at: time, plan: plan, size: size, ppp: ppp)

        let zoomState = plan.zoom?.state(at: time)
        let zoomProgress: CGFloat = {
            guard let s = zoomState, s.scale > 1.001, let settings = plan.zoom?.settings else { return 0 }
            let denom = max(settings.scale - 1.0, 0.25)
            return CGFloat(min(max((s.scale - 1.0) / denom, 0), 1))
        }()

        content = applyZoomAndReframe(to: content, at: time, plan: plan, sourceFrame: frame, targetFrame: outFrame, zoomState: zoomState)

        let normalizedCamera = cameraImage.map { cam in
            cam.transformed(by: CGAffineTransform(translationX: -cam.extent.minX, y: -cam.extent.minY))
        }

        let effectiveFrame: CGRect
        if plan.cameraLayer.layout == .splitRight, normalizedCamera != nil {
            effectiveFrame = CGRect(x: 0, y: 0, width: (outFrame.width * 0.68).rounded(), height: outFrame.height)
            content = fitFill(content, into: effectiveFrame)
        } else {
            effectiveFrame = outFrame
        }

        var output = applyBackground(
            to: content,
            style: plan.background,
            customImage: plan.customBackdropImage,
            frame: effectiveFrame,
            canvasFrame: outFrame,
            zoomProgress: zoomProgress,
            focusX: zoomState?.focusX ?? 0.5
        )
        if let normalizedCamera {
            output = drawCameraLayer(
                normalizedCamera,
                onto: output,
                style: plan.cameraLayer,
                canvasFrame: outFrame
            )
        }
        output = drawKeystrokes(on: output, at: time, plan: plan, size: outSize)
        output = drawCaptions(on: output, at: time, plan: plan, size: outSize)

        return output
            .cropped(to: outFrame)
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
    }

    // MARK: - Stages

    private static func applyBlurAnnotations(
        on image: CIImage,
        at time: Double,
        plan: RenderPlan,
        frame: CGRect
    ) -> CIImage {
        let blurs = plan.annotations.filter { $0.kind == .blur && $0.isActive(at: time) }
        guard !blurs.isEmpty else { return image }

        var result = image
        let radius = max(12.0, min(Double(frame.width), Double(frame.height)) * 0.025)
        for item in blurs {
            let rect = normalizedRect(x: item.x, y: item.y, width: item.width, height: item.height, in: frame.size)
                .intersection(frame)
            guard rect.width >= 2, rect.height >= 2 else { continue }
            let blurred = result
                .cropped(to: frame)
                .clampedToExtent()
                .applyingGaussianBlur(sigma: radius)
                .cropped(to: rect)
            result = blurred.composited(over: result)
        }
        return result
    }

    private static func drawGraphicAnnotations(
        on image: CIImage,
        at time: Double,
        plan: RenderPlan,
        size: CGSize,
        ppp: CGFloat
    ) -> CIImage {
        let graphics = plan.annotations.filter { $0.kind != .blur && $0.isActive(at: time) }
        guard !graphics.isEmpty,
              let overlay = AnnotationRenderer.render(graphics, frameSize: size, pixelsPerPoint: ppp)
        else { return image }
        return overlay.composited(over: image)
    }

    private static func normalizedRect(x: Double, y: Double, width: Double, height: Double, in size: CGSize) -> CGRect {
        let pxWidth = max(0, width) * size.width
        let pxHeight = max(0, height) * size.height
        let pxX = x * size.width
        // Top-left normalized y -> Core Image bottom-left origin.
        let pxY = (1 - y) * size.height - pxHeight
        return CGRect(x: pxX, y: pxY, width: pxWidth, height: pxHeight)
    }

    private static func drawClickPulses(on image: CIImage, at time: Double, plan: RenderPlan, size: CGSize, ppp: CGFloat) -> CIImage {
        var result = image
        for click in plan.clicks where time >= click.time && time < click.time + pulseDuration {
            let p = (time - click.time) / pulseDuration
            let radius = CGFloat(14 + 26 * p) * ppp
            let alpha = 0.5 * (1 - p)
            let center = CGPoint(x: click.x * size.width, y: (1 - click.y) * size.height)
            guard let pulse = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(cgPoint: center),
                "inputRadius0": radius * 0.5,
                "inputRadius1": radius,
                "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: alpha),
                "inputColor1": CIColor(red: 1, green: 1, blue: 1, alpha: 0),
            ])?.outputImage else { continue }
            let bounds = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            result = pulse.cropped(to: bounds).composited(over: result)
        }
        return result
    }

    private static func drawCursor(on image: CIImage, at time: Double, plan: RenderPlan, size: CGSize, ppp: CGFloat) -> CIImage {
        guard let track = plan.cursorTrack, let cursor = plan.cursorImage,
              let position = track.position(at: time),
              (-0.05...1.05).contains(position.x), (-0.05...1.05).contains(position.y)
        else { return image }

        let imageSize = cursor.image.extent.size
        guard imageSize.height > 0 else { return image }
        let scale = CGFloat(cursor.pointHeight * plan.cursorScale) * ppp / imageSize.height
        let tip = CGPoint(x: position.x * size.width, y: (1 - position.y) * size.height)
        // Hotspot is top-left based; Core Image is bottom-left based.
        let origin = CGPoint(
            x: tip.x - cursor.hotspot.x * scale,
            y: tip.y - (imageSize.height - cursor.hotspot.y) * scale
        )
        var placed = cursor.image
            .transformed(by: CGAffineTransform(translationX: -cursor.image.extent.minX, y: -cursor.image.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        if plan.cursorMotionBlur {
            let v = track.velocity(at: time)
            let speed = hypot(v.dx, v.dy)
            if speed > 0.25 {
                let radius = min(14.0, (speed - 0.25) * 8.0) * Double(ppp)
                // Core Image Y is flipped relative to normalized top-left velocity
                let angle = atan2(-v.dy, v.dx)
                if let blurred = CIFilter(name: "CIMotionBlur", parameters: [
                    kCIInputImageKey: placed,
                    kCIInputRadiusKey: radius,
                    kCIInputAngleKey: angle,
                ])?.outputImage {
                    placed = blurred
                }
            }
        }
        placed = placed.transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
        return placed.composited(over: image)
    }

    private static func applyZoomAndReframe(
        to image: CIImage,
        at time: Double,
        plan: RenderPlan,
        sourceFrame: CGRect,
        targetFrame: CGRect,
        zoomState: ZoomState?
    ) -> CIImage {
        let needsAspectCrop = abs(sourceFrame.width - targetFrame.width) > 1.5
            || abs(sourceFrame.height - targetFrame.height) > 1.5
        let scaleValue = zoomState?.scale ?? 1.0

        guard scaleValue > 1.001 || needsAspectCrop else {
            return image.cropped(to: targetFrame)
        }

        // Determine focus anchor (zoom focus when zooming, else smoothed cursor, else center).
        let cursorPos = plan.cursorTrack?.position(at: time)
        let focusX: CGFloat
        let focusY: CGFloat
        if let zoomState, scaleValue > 1.001 {
            focusX = CGFloat(zoomState.focusX)
            focusY = CGFloat(zoomState.focusY)
        } else if let cursorPos, (0...1).contains(cursorPos.x), (0...1).contains(cursorPos.y) {
            focusX = CGFloat(cursorPos.x)
            focusY = CGFloat(cursorPos.y)
        } else {
            focusX = 0.5
            focusY = 0.5
        }

        // Start with the zoom crop in top-left source coordinates, then adapt its aspect to targetFrame.
        let zoomCrop = zoomState?.visibleRect(in: sourceFrame.size) ?? sourceFrame
        let targetAspect = targetFrame.width / max(targetFrame.height, 1)
        let cropAspect = zoomCrop.width / max(zoomCrop.height, 1)

        var visible = zoomCrop
        if abs(targetAspect - cropAspect) > 0.01 {
            if cropAspect > targetAspect {
                let newW = visible.height * targetAspect
                let cx = min(max(focusX * sourceFrame.width, newW / 2), sourceFrame.width - newW / 2)
                visible = CGRect(x: cx - newW / 2, y: visible.minY, width: newW, height: visible.height)
            } else {
                let newH = visible.width / targetAspect
                let cy = min(max(focusY * sourceFrame.height, newH / 2), sourceFrame.height - newH / 2)
                visible = CGRect(x: visible.minX, y: cy - newH / 2, width: visible.width, height: newH)
            }
        }

        // Top-left visible -> Core Image bottom-left origin, scaled to fill targetFrame cleanly.
        let originY = sourceFrame.height - visible.maxY
        let sx = targetFrame.width / max(visible.width, 1)
        let sy = targetFrame.height / max(visible.height, 1)
        let transform = CGAffineTransform(translationX: -visible.minX, y: -originY)
            .concatenating(CGAffineTransform(scaleX: sx, y: sy))
        return image
            .cropped(to: sourceFrame)
            .clampedToExtent()
            .transformed(by: transform, highQualityDownsample: true)
            .cropped(to: targetFrame)
    }

    private static func fitFill(_ image: CIImage, into rect: CGRect) -> CIImage {
        let ext = image.extent
        guard ext.width > 0, ext.height > 0 else { return image }
        let s = max(rect.width / ext.width, rect.height / ext.height)
        let w = ext.width * s
        let h = ext.height * s
        let dx = rect.minX + (rect.width - w) / 2 - ext.minX * s
        let dy = rect.minY + (rect.height - h) / 2 - ext.minY * s
        return image
            .transformed(by: CGAffineTransform(scaleX: s, y: s), highQualityDownsample: true)
            .transformed(by: CGAffineTransform(translationX: dx, y: dy))
            .cropped(to: rect)
    }

    private static func applyBackground(
        to image: CIImage,
        style: BackdropStyle,
        customImage: CIImage?,
        frame: CGRect,
        canvasFrame: CGRect,
        zoomProgress: CGFloat,
        focusX: Double
    ) -> CIImage {
        guard style.isVisible || abs(canvasFrame.width - frame.width) > 1.5 else {
            return applyTilt3DIfNeeded(to: image, in: frame, style: style, zoomProgress: zoomProgress, focusX: focusX)
        }
        let pad = style.enabled ? CGFloat(min(max(style.padding, 0), 0.25)) : 0
        let scaleX = (frame.width * (1 - 2 * pad)) / max(frame.width, 1)
        let inner = CGRect(
            x: frame.minX + frame.width * pad,
            y: frame.minY + frame.height * pad,
            width: frame.width * scaleX,
            height: frame.height * (1 - 2 * pad)
        )
        let radius = style.enabled
            ? CGFloat(min(max(style.cornerRadius, 0), 0.1)) * min(inner.width, inner.height)
            : 0

        var video = image
            .transformed(by: CGAffineTransform(translationX: -frame.minX, y: -frame.minY))
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: 1 - 2 * pad), highQualityDownsample: true)
            .transformed(by: CGAffineTransform(translationX: inner.minX, y: inner.minY))
        video = applyTilt3DIfNeeded(to: video, in: inner, style: style, zoomProgress: zoomProgress, focusX: focusX)

        let rounded = radius > 0.5 ? (roundedRect(inner, radius: radius, color: .white).map { mask in
            video.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage.empty(),
                kCIInputMaskImageKey: mask,
            ])
        } ?? video) : video

        var canvas: CIImage
        if let customImage, customImage.extent.width > 0, customImage.extent.height > 0 {
            canvas = aspectFillBackdrop(customImage, into: canvasFrame, blur: style.customImageBlur)
        } else {
            canvas = backdrop(for: style.preset, frame: canvasFrame)
        }

        if style.enabled && style.shadow, let shadow = roundedRect(
            inner.offsetBy(dx: 0, dy: -canvasFrame.height * 0.012), radius: radius,
            color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.45)
        ) {
            canvas = shadow
                .applyingGaussianBlur(sigma: Double(canvasFrame.height) * 0.018)
                .cropped(to: canvasFrame)
                .composited(over: canvas)
        }
        return rounded.composited(over: canvas).cropped(to: canvasFrame)
    }

    private static func applyTilt3DIfNeeded(
        to image: CIImage,
        in rect: CGRect,
        style: BackdropStyle,
        zoomProgress: CGFloat,
        focusX: Double
    ) -> CIImage {
        let strength = CGFloat(min(max(style.tilt3D, 0), 1)) * max(zoomProgress, 0.25)
        guard style.tilt3D > 0.01, strength > 0.01, rect.width > 10, rect.height > 10 else {
            return image
        }
        let dir: CGFloat = focusX < 0.5 ? 1 : -1
        let insetY = rect.height * 0.045 * strength
        let insetX = rect.width * 0.02 * strength
        let tl = dir > 0
            ? CGPoint(x: rect.minX, y: rect.maxY)
            : CGPoint(x: rect.minX + insetX, y: rect.maxY - insetY)
        let tr = dir > 0
            ? CGPoint(x: rect.maxX - insetX, y: rect.maxY - insetY)
            : CGPoint(x: rect.maxX, y: rect.maxY)
        let bl = dir > 0
            ? CGPoint(x: rect.minX, y: rect.minY)
            : CGPoint(x: rect.minX + insetX, y: rect.minY + insetY)
        let br = dir > 0
            ? CGPoint(x: rect.maxX - insetX, y: rect.minY + insetY)
            : CGPoint(x: rect.maxX, y: rect.minY)
        return image.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(cgPoint: tl),
            "inputTopRight": CIVector(cgPoint: tr),
            "inputBottomLeft": CIVector(cgPoint: bl),
            "inputBottomRight": CIVector(cgPoint: br),
        ])
    }

    private static func drawCameraLayer(
        _ cam: CIImage,
        onto canvas: CIImage,
        style: CameraLayerStyle,
        canvasFrame: CGRect
    ) -> CIImage {
        guard style.layout != .hidden, cam.extent.width > 0, cam.extent.height > 0 else { return canvas }

        switch style.layout {
        case .hidden:
            return canvas
        case .splitRight:
            let rightX = (canvasFrame.width * 0.68).rounded()
            let splitRect = CGRect(
                x: rightX,
                y: canvasFrame.height * 0.04,
                width: canvasFrame.width - rightX - canvasFrame.width * 0.02,
                height: canvasFrame.height * 0.92
            )
            let radius = min(splitRect.width, splitRect.height) * 0.06
            let filled = fitFill(cam, into: splitRect)
            let masked = roundedRect(splitRect, radius: radius, color: .white).map { mask in
                filled.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: CIImage.empty(),
                    kCIInputMaskImageKey: mask,
                ])
            } ?? filled
            return masked.composited(over: canvas)

        case .cornerBubble:
            let diam = max(48, min(canvasFrame.width, canvasFrame.height) * CGFloat(min(max(style.sizeFraction, 0.12), 0.40)))
            let cx = CGFloat(min(max(style.normalizedX, 0.1), 0.9)) * canvasFrame.width
            // normalizedY is top-left; Core Image is bottom-left.
            let cy = (1 - CGFloat(min(max(style.normalizedY, 0.1), 0.9))) * canvasFrame.height
            let bubbleRect = CGRect(x: cx - diam / 2, y: cy - diam / 2, width: diam, height: diam)
            let radius = diam * 0.5 * CGFloat(min(max(style.roundness, 0.15), 1.0))

            var result = canvas
            if let shadow = roundedRect(
                bubbleRect.offsetBy(dx: 0, dy: -diam * 0.05),
                radius: radius,
                color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.45)
            ) {
                result = shadow.applyingGaussianBlur(sigma: Double(diam) * 0.08).cropped(to: canvasFrame).composited(over: result)
            }
            if let border = roundedRect(bubbleRect.insetBy(dx: -3, dy: -3), radius: radius + 3, color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.85)) {
                result = border.composited(over: result)
            }
            let filled = fitFill(cam, into: bubbleRect)
            let masked = roundedRect(bubbleRect, radius: radius, color: .white).map { mask in
                filled.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: CIImage.empty(),
                    kCIInputMaskImageKey: mask,
                ])
            } ?? filled
            return masked.composited(over: result)
        }
    }

    private static func drawKeystrokes(on image: CIImage, at time: Double, plan: RenderPlan, size: CGSize) -> CIImage {
        let active = plan.keystrokes.filter { $0.isActive(at: time) }.suffix(2)
        guard !active.isEmpty else { return image }
        let label = active.map(\.label).joined(separator: "   ")
        guard let pill = KeystrokeHUDRenderer.image(text: label, frameSize: size) else { return image }
        let pillSize = pill.extent.size
        let baseY = plan.captions.contains(where: { time >= $0.start && time < $0.end })
            ? size.height * 0.16
            : size.height * 0.06
        let origin = CGPoint(x: (size.width - pillSize.width) / 2, y: baseY)
        let placed = pill
            .transformed(by: CGAffineTransform(translationX: -pill.extent.minX, y: -pill.extent.minY))
            .transformed(by: CGAffineTransform(translationX: origin.x.rounded(), y: origin.y.rounded()))
        return placed.composited(over: image)
    }

    private static func aspectFillBackdrop(_ source: CIImage, into frame: CGRect, blur: Double) -> CIImage {
        let extent = source.extent
        let scale = max(frame.width / extent.width, frame.height / extent.height)
        let scaledW = extent.width * scale
        let scaledH = extent.height * scale
        let dx = (frame.width - scaledW) / 2 - extent.minX * scale
        let dy = (frame.height - scaledH) / 2 - extent.minY * scale
        var image = source
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
            .transformed(by: CGAffineTransform(translationX: dx, y: dy))
        if blur > 0.1 {
            image = image.clampedToExtent().applyingGaussianBlur(sigma: blur)
        }
        return image.cropped(to: frame)
    }

    private static func drawCaptions(on image: CIImage, at time: Double, plan: RenderPlan, size: CGSize) -> CIImage {
        guard let caption = plan.captions.first(where: { time >= $0.start && time < $0.end }) else { return image }
        let captionSize = caption.image.extent.size
        let origin = CGPoint(x: (size.width - captionSize.width) / 2, y: size.height * 0.06)
        let placed = caption.image
            .transformed(by: CGAffineTransform(translationX: -caption.image.extent.minX, y: -caption.image.extent.minY))
            .transformed(by: CGAffineTransform(translationX: origin.x.rounded(), y: origin.y.rounded()))
        return placed.composited(over: image)
    }

    // MARK: - Shapes

    private static func roundedRect(_ rect: CGRect, radius: CGFloat, color: CIColor) -> CIImage? {
        CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: rect),
            "inputRadius": radius,
            "inputColor": color,
        ])?.outputImage
    }

    private static func backdrop(for preset: BackdropStyle.Preset, frame: CGRect) -> CIImage {
        let colors = preset.colors.map { CIColor(red: $0.red, green: $0.green, blue: $0.blue, alpha: $0.alpha) }
        guard colors.count >= 2,
              let gradient = CIFilter(name: "CILinearGradient", parameters: [
                  "inputPoint0": CIVector(x: 0, y: frame.height),   // top-left
                  "inputPoint1": CIVector(x: frame.width, y: 0),    // bottom-right
                  "inputColor0": colors[0],
                  "inputColor1": colors[1],
              ])?.outputImage
        else {
            return CIImage(color: colors.first ?? .black).cropped(to: frame)
        }
        return gradient.cropped(to: frame)
    }
}

/// Draws caption text into a bitmap with CoreText (no AppKit, safe off the main thread).
public enum CaptionRenderer {
    public static func image(lines: [String], frameSize: CGSize, style: CaptionStyle) -> CIImage? {
        let lines = lines.filter { !$0.isEmpty }
        guard !lines.isEmpty, frameSize.height > 0 else { return nil }

        let fontSize = max(14, frameSize.height * CGFloat(style.fontScale))
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ]
        let ctLines = lines.map { CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: attributes)) }

        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let widths = ctLines.map { CGFloat(CTLineGetTypographicBounds($0, &ascent, &descent, &leading)) }
        let lineHeight = (ascent + descent) * 1.2
        let padX = fontSize * 0.6, padY = fontSize * 0.35
        let maxWidth = min(widths.max() ?? 0, frameSize.width * 0.9 - padX * 2)
        let width = Int((maxWidth + padX * 2).rounded(.up))
        let height = Int((lineHeight * CGFloat(ctLines.count) + padY * 2).rounded(.up))

        guard width > 0, height > 0,
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }

        let box = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(gray: 0, alpha: 0.62))
        context.addPath(CGPath(roundedRect: box, cornerWidth: fontSize * 0.35, cornerHeight: fontSize * 0.35, transform: nil))
        context.fillPath()

        for (index, line) in ctLines.enumerated() {
            let lineWidth = min(widths[index], maxWidth)
            let baseline = CGFloat(height) - padY - lineHeight * CGFloat(index) - ascent - (lineHeight - ascent - descent) / 2
            context.textPosition = CGPoint(x: (CGFloat(width) - lineWidth) / 2, y: baseline)
            CTLineDraw(line, context)
        }

        return context.makeImage().map { CIImage(cgImage: $0) }
    }
}

/// Draws box, arrow, and text callout overlays using CoreGraphics + CoreText (safe off main thread).
public enum AnnotationRenderer {
    public static func render(
        _ annotations: [AnnotationOverlay],
        frameSize: CGSize,
        pixelsPerPoint ppp: CGFloat
    ) -> CIImage? {
        let width = Int(frameSize.width.rounded())
        let height = Int(frameSize.height.rounded())
        guard width > 0, height > 0,
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }

        for item in annotations {
            switch item.kind {
            case .box:
                drawBox(item, in: context, size: frameSize, ppp: ppp)
            case .arrow:
                drawArrow(item, in: context, size: frameSize, ppp: ppp)
            case .text:
                drawTextBadge(item, in: context, size: frameSize)
            case .blur:
                break
            }
        }
        return context.makeImage().map { CIImage(cgImage: $0) }
    }

    private static func drawBox(_ item: AnnotationOverlay, in ctx: CGContext, size: CGSize, ppp: CGFloat) {
        let boxW = max(8, CGFloat(item.width) * size.width)
        let boxH = max(8, CGFloat(item.height) * size.height)
        let boxX = CGFloat(item.x) * size.width
        let boxY = (1 - CGFloat(item.y)) * size.height - boxH
        let rect = CGRect(x: boxX, y: boxY, width: boxW, height: boxH)

        ctx.saveGState()
        defer { ctx.restoreGState() }
        let lineWidth = max(2, 3.0 * ppp * CGFloat(item.strokeScale))
        let radius = min(14 * ppp, min(boxW, boxH) * 0.25)
        ctx.setStrokeColor(item.color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.strokePath()
    }

    private static func drawArrow(_ item: AnnotationOverlay, in ctx: CGContext, size: CGSize, ppp: CGFloat) {
        let start = CGPoint(x: CGFloat(item.x) * size.width, y: (1 - CGFloat(item.y)) * size.height)
        let end = CGPoint(x: CGFloat(item.width) * size.width, y: (1 - CGFloat(item.height)) * size.height)
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 4 else { return }

        ctx.saveGState()
        defer { ctx.restoreGState() }
        let lineWidth = max(2.5, 3.5 * ppp * CGFloat(item.strokeScale))
        ctx.setStrokeColor(item.color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        ctx.move(to: start)
        ctx.addLine(to: end)
        ctx.strokePath()

        let headLength = min(28 * ppp, max(12 * ppp, length * 0.25))
        let angle = atan2(dy, dx)
        let spread: CGFloat = .pi / 7
        let wing1 = CGPoint(x: end.x - headLength * cos(angle - spread), y: end.y - headLength * sin(angle - spread))
        let wing2 = CGPoint(x: end.x - headLength * cos(angle + spread), y: end.y - headLength * sin(angle + spread))
        ctx.move(to: wing1)
        ctx.addLine(to: end)
        ctx.addLine(to: wing2)
        ctx.strokePath()
    }

    private static func drawTextBadge(_ item: AnnotationOverlay, in ctx: CGContext, size: CGSize) {
        let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let fontSize = max(14, size.height * CGFloat(item.fontScale))
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        let padX = fontSize * 0.55
        let padY = fontSize * 0.32
        let pillW = textWidth + padX * 2
        let pillH = ascent + descent + padY * 2
        let center = CGPoint(x: CGFloat(item.x) * size.width, y: (1 - CGFloat(item.y)) * size.height)
        let pill = CGRect(x: center.x - pillW / 2, y: center.y - pillH / 2, width: pillW, height: pillH)

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(item.color.cgColor)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: fontSize * 0.35, cornerHeight: fontSize * 0.35, transform: nil))
        ctx.fillPath()

        let baseline = pill.minY + padY + descent
        ctx.textPosition = CGPoint(x: pill.minX + padX, y: baseline)
        CTLineDraw(line, ctx)
    }
}

/// Renders compact keycap pills (e.g. `⌘C`) using CoreGraphics + CoreText.
public enum KeystrokeHUDRenderer {
    public static func image(text: String, frameSize: CGSize) -> CIImage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, frameSize.height > 0 else { return nil }

        let fontSize = max(14, frameSize.height * 0.028)
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: trimmed, attributes: attributes))
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let textW = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        let padX = fontSize * 0.72
        let padY = fontSize * 0.36
        let width = Int((textW + padX * 2).rounded(.up))
        let height = Int((ascent + descent + padY * 2).rounded(.up))
        guard width > 0, height > 0,
              let ctx = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }

        let box = CGRect(x: 0.5, y: 0.5, width: CGFloat(width) - 1, height: CGFloat(height) - 1)
        let corner = fontSize * 0.42
        let path = CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil)
        ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 0.84))
        ctx.addPath(path)
        ctx.fillPath()

        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.25))
        ctx.setLineWidth(1.5)
        ctx.addPath(path)
        ctx.strokePath()

        ctx.textPosition = CGPoint(x: padX, y: padY + descent)
        CTLineDraw(line, ctx)
        return ctx.makeImage().map { CIImage(cgImage: $0) }
    }
}
