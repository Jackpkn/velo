import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import VeloCore

/// Unwraps a cursor position (`#require` can't unwrap optional tuples).
private func at(_ track: CursorTrack, _ time: Double) throws -> (x: Double, y: Double) {
    let position = track.position(at: time)
    try #require(position != nil)
    return position!
}

@Suite("Cursor track")
struct CursorTrackTests {
    @Test func emptyTrackHasNoPosition() {
        #expect(CursorTrack(samples: []).position(at: 1) == nil)
    }

    @Test func holdsAndInterpolatesWithoutSmoothing() throws {
        let track = CursorTrack(samples: [
            CursorSample(time: 0, x: 0, y: 0),
            CursorSample(time: 1, x: 1, y: 0.5),
        ], smoothing: 0)
        let start = try at(track, 0)
        #expect(start.x == 0)
        // Sample-and-hold: before the second sample the pointer hasn't moved yet.
        #expect(try at(track, 0.5).x == 0)
        #expect(try at(track, 1).x == 1)
        // Clamped outside the recorded range.
        #expect(try at(track, 5).y == 0.5)
        #expect(try at(track, -5).x == 0)
    }

    @Test func smoothingRemovesJitter() throws {
        // Pointer jittering ±0.05 around 0.5 every frame.
        let samples = (0..<120).map { i in
            CursorSample(time: Double(i) / 60, x: 0.5 + (i.isMultiple(of: 2) ? 0.05 : -0.05), y: 0.5)
        }
        let raw = CursorTrack(samples: samples, smoothing: 0)
        let smooth = CursorTrack(samples: samples, smoothing: 0.08)

        func spread(_ track: CursorTrack) throws -> Double {
            var xs: [Double] = []
            for frame in 30..<90 {
                xs.append(try at(track, Double(frame) / 60).x)
            }
            return (xs.max() ?? 0) - (xs.min() ?? 0)
        }
        #expect(try spread(raw) > 0.09)
        #expect(try spread(smooth) < 0.01)
    }

    @Test func smoothingPreservesStillPositions() throws {
        let track = CursorTrack(samples: [
            CursorSample(time: 0, x: 0.3, y: 0.7),
            CursorSample(time: 2, x: 0.3, y: 0.7),
        ])
        let p = try at(track, 1)
        #expect(abs(p.x - 0.3) < 1e-9)
        #expect(abs(p.y - 0.7) < 1e-9)
    }
}

@Suite("Zoom track editing")
struct ZoomTrackEditorTests {
    @Test func addsCenteredSegmentInFreeSpace() throws {
        var editor = ZoomTrackEditor(segments: [], duration: 20, transition: 0.6)
        let added = editor.add(at: 10, x: 0.2, y: 0.8)
        let index = try #require(added)
        let segment = editor.segments[index]
        #expect(segment.start == 8.5)
        #expect(segment.end == 11.5)
        #expect(abs(segment.zoomInEnd - 9.1) < 1e-9)
        #expect(segment.focuses.first?.x == 0.2)
    }

    @Test func addFitsBetweenNeighbours() throws {
        var editor = ZoomTrackEditor(segments: [], duration: 20)
        editor.add(at: 2)   // 0.5–3.5
        editor.add(at: 6)   // 4.5–7.5
        let added = editor.add(at: 4) // only 3.5–4.5 is free
        let index = try #require(added)
        #expect(editor.segments.count == 3)
        #expect(editor.segments[index].start == 3.5)
        #expect(editor.segments[index].end == 4.5)
    }

    @Test func refusesWhenNoRoom() {
        var editor = ZoomTrackEditor(segments: [], duration: 0.5)
        #expect(editor.add(at: 0.2) == nil)
    }

    @Test func moveIsClampedBetweenNeighbours() {
        var editor = ZoomTrackEditor(segments: [], duration: 20)
        editor.add(at: 2)   // 0.5–3.5
        editor.add(at: 10)  // 8.5–11.5
        editor.move(1, toStart: 1)
        #expect(editor.segments[1].start == 3.5)   // stops at the neighbour
        editor.move(1, toStart: 50)
        #expect(editor.segments[1].end == 20)      // stops at the clip end
        #expect(editor.segments[1].length == 3)
    }

    @Test func resizeKeepsMinimumLengthAndProportionalTransitions() {
        var editor = ZoomTrackEditor(segments: [], duration: 20, transition: 0.6)
        editor.add(at: 10) // 8.5–11.5
        editor.resize(0, end: 8.6)
        #expect(abs(editor.segments[0].length - ZoomTrackEditor.minimumLength) < 1e-9)
        // Transition limited to 40% of a short segment.
        #expect(abs((editor.segments[0].zoomInEnd - editor.segments[0].zoomInStart) - 0.32) < 1e-9)
        editor.resize(0, start: 2, end: 15)
        #expect(editor.segments[0].start == 2)
        #expect(editor.segments[0].end == 15)
    }

    @Test func setFocusAndRemove() {
        var editor = ZoomTrackEditor(segments: [], duration: 20)
        editor.add(at: 5)
        editor.setFocus(0, x: 2, y: -1)
        #expect(editor.segments[0].focuses.count == 1)
        #expect(editor.segments[0].focuses[0].x == 1)
        #expect(editor.segments[0].focuses[0].y == 0)
        #expect(editor.index(at: 5) == 0)
        editor.remove(at: 0)
        #expect(editor.segments.isEmpty)
    }
}

@Suite("Edit settings")
struct EditSettingsTests {
    @Test func colorsRoundTripThroughHex() throws {
        let color = try #require(RGBAColor(hex: "#FF7E5F"))
        #expect(color.hex == "#FF7E5F")
        #expect(try #require(RGBAColor(hex: "11223380")).hex == "#11223380")
        #expect(RGBAColor(hex: "nope") == nil)
    }

    @Test func roundTripsAndToleratesMissingKeys() throws {
        var settings = EditSettings()
        settings.trimStart = 1
        settings.background.enabled = true
        settings.zoomSegments = ZoomTrackEditor(segments: [], duration: 10).segments
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(EditSettings.self, from: data) == settings)

        let partial = try JSONDecoder().decode(EditSettings.self, from: Data(#"{"zoomEnabled": false}"#.utf8))
        #expect(partial.zoomEnabled == false)
        #expect(partial.background == BackdropStyle())
    }

    @Test func defaultsFollowTheRecording() {
        let hidden = InteractionLog(captureSize: .init(width: 1, height: 1), duration: 1,
                                    events: [InteractionEvent(time: 0.5, x: 0, y: 0, kind: .leftClick)],
                                    systemCursorHidden: true)
        let settings = EditSettings(log: hidden)
        #expect(settings.cursor.renderCursor)
        #expect(settings.zoomEnabled)
        #expect(!EditSettings(log: nil).zoomEnabled)
    }

    @Test func decodesVersion1InteractionLogs() throws {
        let v1 = #"{"version":1,"captureWidth":100,"captureHeight":50,"duration":3,"events":[]}"#
        let log = try JSONDecoder().decode(InteractionLog.self, from: Data(v1.utf8))
        #expect(log.cursor.isEmpty)
        #expect(!log.systemCursorHidden)
    }
}

@Suite("Compositor")
struct CompositorTests {
    private let size = CGSize(width: 200, height: 100)
    private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])

    private func gray(_ value: CGFloat) -> CIImage {
        CIImage(color: CIColor(red: value, green: value, blue: value)).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// RGBA of the pixel at a top-left based point.
    private func pixel(_ image: CIImage, x: Int, y: Int) -> [Int] {
        var rgba = [UInt8](repeating: 0, count: 4)
        let rect = CGRect(x: x, y: Int(size.height) - 1 - y, width: 1, height: 1)
        context.render(image, toBitmap: &rgba, rowBytes: 4, bounds: rect, format: .RGBA8,
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return rgba.map(Int.init)
    }

    @Test func identityPlanReturnsSource() {
        let source = gray(0.5)
        #expect(RenderPlan().isIdentity)
        #expect(Compositor.render(source, at: 0, plan: RenderPlan()) === source)
    }

    @Test func backgroundFramesTheVideo() {
        var plan = RenderPlan()
        plan.background.enabled = true
        plan.background.presetID = "black"
        plan.background.padding = 0.1
        plan.background.shadow = false
        let output = Compositor.render(gray(1), at: 0, plan: plan)

        #expect(output.extent == CGRect(origin: .zero, size: size))
        #expect(pixel(output, x: 2, y: 2)[0] < 10)        // padding shows the black backdrop
        #expect(pixel(output, x: 100, y: 50)[0] > 245)    // the video sits in the middle
        // Rounded corner: just inside the inset corner is still backdrop.
        #expect(pixel(output, x: 20, y: 10)[0] < 128)
    }

    @Test func drawsCursorAtTrackedPosition() {
        var plan = RenderPlan()
        plan.captureWidthPoints = 200 // 1 px per point
        plan.cursorTrack = CursorTrack(samples: [CursorSample(time: 0, x: 0.25, y: 0.5)], smoothing: 0)
        // 10×10 solid red square cursor with its hotspot at the top-left corner.
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 10, height: 10))
        plan.cursorImage = CursorImage(image: red, hotspot: .zero, pointHeight: 10)
        let output = Compositor.render(gray(0), at: 0, plan: plan)

        // Tip at (50, 50): the square extends right and down from there.
        #expect(pixel(output, x: 54, y: 54)[0] > 245)
        #expect(pixel(output, x: 45, y: 45)[0] < 10)
    }

    @Test func pulsesOnlyAroundClicks() {
        var plan = RenderPlan()
        plan.captureWidthPoints = 200
        plan.clicks = [InteractionEvent(time: 1, x: 0.5, y: 0.5, kind: .leftClick)]
        #expect(pixel(Compositor.render(gray(0), at: 1.05, plan: plan), x: 100, y: 50)[0] > 60)
        #expect(pixel(Compositor.render(gray(0), at: 0.5, plan: plan), x: 100, y: 50)[0] < 5)
        #expect(pixel(Compositor.render(gray(0), at: 2, plan: plan), x: 100, y: 50)[0] < 5)
    }

    @Test func captionsAppearOnlyDuringTheirCue() throws {
        let image = try #require(CaptionRenderer.image(lines: ["Hello world"], frameSize: CGSize(width: 1280, height: 720), style: CaptionStyle()))
        #expect(image.extent.width > 50)

        var plan = RenderPlan()
        let white = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 40, height: 10))
        plan.captions = [CaptionOverlay(start: 1, end: 2, image: white)]
        // Placed bottom-centre, 6% up from the bottom.
        #expect(pixel(Compositor.render(gray(0), at: 1.5, plan: plan), x: 100, y: 90)[0] > 245)
        #expect(pixel(Compositor.render(gray(0), at: 2.5, plan: plan), x: 100, y: 90)[0] < 10)
    }

    @Test func annotationsRenderBoxArrowTextAndBlurOnlyInWindow() throws {
        var plan = RenderPlan()
        plan.captureWidthPoints = 200
        plan.annotations = [
            AnnotationOverlay(
                kind: .box, start: 1, end: 2,
                x: 0.2, y: 0.2, width: 0.6, height: 0.6,
                color: RGBAColor(red: 1, green: 0, blue: 0)
            ),
            AnnotationOverlay(
                kind: .text, start: 1, end: 2,
                x: 0.5, y: 0.5, text: "Look",
                color: RGBAColor(red: 0, green: 0, blue: 1)
            ),
        ]
        let active = Compositor.render(gray(0), at: 1.5, plan: plan)
        let center = pixel(active, x: 100, y: 50)
        // Blue pill badge around the center overrides black.
        #expect(center[2] > 180)
        // Outside window returns untouched black.
        let inactive = Compositor.render(gray(0), at: 3.0, plan: plan)
        #expect(pixel(inactive, x: 100, y: 50)[0] < 5)

        // EditSettings round-trips annotations cleanly and tolerates old JSON without them.
        var settings = EditSettings()
        settings.annotations = plan.annotations
        settings.background.customImagePath = "/tmp/bg.png"
        settings.background.customImageBlur = 8
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(EditSettings.self, from: encoded)
        #expect(decoded == settings)
    }

    @Test func customBackdropImageFramesVideo() {
        var plan = RenderPlan()
        plan.background.enabled = true
        plan.background.padding = 0.1
        plan.background.shadow = false
        plan.customBackdropImage = CIImage(color: CIColor(red: 0, green: 1, blue: 0))
            .cropped(to: CGRect(x: 0, y: 0, width: 50, height: 50))
        let output = Compositor.render(gray(1), at: 0, plan: plan)
        // Outer padding displays green custom backdrop.
        let outer = pixel(output, x: 2, y: 2)
        #expect(outer[1] > 240 && outer[0] < 10)
        // Center displays white video.
        #expect(pixel(output, x: 100, y: 50)[0] > 245)
    }
}
