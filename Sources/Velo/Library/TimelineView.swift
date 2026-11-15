import SwiftUI
import VeloCore

/// Trim slider plus a lane of zoom segments that can be selected, dragged and resized.
struct TimelineView: View {
    @ObservedObject var editor: EditorModel
    var showsZoomLane = true

    var body: some View {
        VStack(spacing: 6) {
            TrimSlider(
                range: Binding(get: { editor.trim }, set: { editor.trim = $0 }),
                currentTime: editor.currentTime,
                onScrub: editor.seek(to:)
            )
            if !editor.settings.cutRanges.isEmpty || !editor.settings.speedSegments.isEmpty || !editor.effectiveChapters.isEmpty {
                TimelineMarksLane(editor: editor)
                    .padding(.horizontal, TrimSlider.handleWidth)
            }
            if showsZoomLane {
                ZoomLane(editor: editor)
                    .padding(.horizontal, TrimSlider.handleWidth)
            }
        }
    }
}

/// Visual strip showing cut-out spans (red), speed ramps (cyan), and chapter bookmarks (amber).
private struct TimelineMarksLane: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let total = max(editor.duration, 0.01)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(.quaternary.opacity(0.4))

                ForEach(editor.settings.cutRanges) { cut in
                    let x = CGFloat(cut.start / total) * w
                    let span = max(4, CGFloat(cut.duration / total) * w)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.red.opacity(0.55))
                        .frame(width: span, height: 14)
                        .offset(x: x)
                        .onTapGesture { editor.removeCut(cut.id) }
                        .help("Cut \(DurationFormatter.string(seconds: cut.start))–\(DurationFormatter.string(seconds: cut.end)) (click to restore)")
                }

                ForEach(editor.settings.speedSegments) { seg in
                    let x = CGFloat(seg.start / total) * w
                    let span = max(6, CGFloat(seg.duration / total) * w)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.cyan.opacity(0.55))
                        .frame(width: span, height: 14)
                        .offset(x: x)
                        .onTapGesture { editor.removeSpeedSegment(seg.id) }
                        .help("\(seg.rate.formatted(.number.precision(.fractionLength(0...1))))× speed ramp (click to remove)")
                }

                ForEach(editor.effectiveChapters) { ch in
                    let x = CGFloat(ch.time / total) * w
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 8, height: 8)
                        .offset(x: max(0, min(w - 8, x - 4)))
                        .onTapGesture { editor.seek(to: ch.time) }
                        .help("\(ch.title) (\(DurationFormatter.string(seconds: ch.time)))")
                }
            }
        }
        .frame(height: 14)
    }
}

private struct ZoomLane: View {
    @ObservedObject var editor: EditorModel
    @ViewState private var dragOrigin: Double? = nil

    private let height: CGFloat = 24

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(.quaternary.opacity(0.6))
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { location in
                        editor.addZoom(at: seconds(at: location.x, width: width))
                    }
                    .onTapGesture { editor.selectedZoom = nil }

                if editor.zoomSegments.isEmpty {
                    Text("Double-click to add a zoom")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 8)
                        .allowsHitTesting(false)
                }

                ForEach(Array(editor.zoomSegments.enumerated()), id: \.offset) { index, segment in
                    segmentView(index: index, segment: segment, width: width)
                }
            }
            .coordinateSpace(name: "zoomLane")
            .opacity(editor.settings.zoomEnabled ? 1 : 0.4)
        }
        .frame(height: height)
        .accessibilityLabel("Zoom segments")
    }

    @ViewBuilder
    private func segmentView(index: Int, segment: ZoomSegment, width: CGFloat) -> some View {
        let x = xPosition(segment.start, width: width)
        let segmentWidth = max(8, xPosition(segment.end, width: width) - x)
        let selected = editor.selectedZoom == index

        RoundedRectangle(cornerRadius: 5)
            .fill(Color.purple.opacity(selected ? 0.85 : 0.55))
            .overlay(
                RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(selected ? 0.9 : 0.2), lineWidth: selected ? 2 : 1)
            )
            .overlay(
                Label(editor.settings.zoom.scale.formatted(.number.precision(.fractionLength(0...1))) + "×", systemImage: "plus.magnifyingglass")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .opacity(segmentWidth > 56 ? 1 : 0)
            )
            .overlay(alignment: .leading) { edgeHandle(index: index, isStart: true, width: width) }
            .overlay(alignment: .trailing) { edgeHandle(index: index, isStart: false, width: width) }
            .frame(width: segmentWidth, height: height)
            .offset(x: x)
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .named("zoomLane"))
                    .onChanged { value in
                        if dragOrigin == nil {
                            dragOrigin = segment.start
                            editor.selectedZoom = index
                        }
                        let delta = Double(value.translation.width / width) * editor.duration
                        editor.moveZoom(index, toStart: (dragOrigin ?? segment.start) + delta)
                    }
                    .onEnded { _ in dragOrigin = nil }
            )
            .simultaneousGesture(TapGesture().onEnded { editor.selectedZoom = index })
            .help("Drag to move · drag edges to resize · click the video to aim")
    }

    private func edgeHandle(index: Int, isStart: Bool, width: CGFloat) -> some View {
        Rectangle()
            .fill(.white.opacity(0.001))
            .frame(width: 7)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("zoomLane"))
                    .onChanged { value in
                        editor.selectedZoom = index
                        let t = seconds(at: value.location.x, width: width)
                        if isStart { editor.resizeZoom(index, start: t) } else { editor.resizeZoom(index, end: t) }
                    }
            )
    }

    private func xPosition(_ seconds: Double, width: CGFloat) -> CGFloat {
        guard editor.duration > 0 else { return 0 }
        return CGFloat(min(max(seconds / editor.duration, 0), 1)) * width
    }

    private func seconds(at x: CGFloat, width: CGFloat) -> Double {
        Double(min(max(x / width, 0), 1)) * editor.duration
    }
}

/// Shown over the player while a zoom is selected: outlines the zoomed area and
/// lets the user click to choose where the zoom points.
enum VideoLayout {
    static func fittedRect(content: CGSize, in container: CGSize) -> CGRect {
        guard content.width > 0, content.height > 0 else { return CGRect(origin: .zero, size: container) }
        let scale = min(container.width / content.width, container.height / content.height)
        let size = CGSize(width: content.width * scale, height: content.height * scale)
        return CGRect(x: (container.width - size.width) / 2, y: (container.height - size.height) / 2,
                      width: size.width, height: size.height)
    }
}

/// Shown over the video while a zoom segment is selected, letting the user
/// click where the camera should point.
struct ZoomAimOverlay: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        GeometryReader { geometry in
            let video = VideoLayout.fittedRect(content: editor.videoSize, in: geometry.size)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard video.width > 0, video.height > 0 else { return }
                        editor.aimSelectedZoom(
                            x: Double((location.x - video.minX) / video.width),
                            y: Double((location.y - video.minY) / video.height)
                        )
                    }

                if let state = editor.selectedZoomState {
                    let visible = state.visibleRect(in: video.size).offsetBy(dx: video.minX, dy: video.minY)
                    Path { path in
                        path.addRect(video)
                        path.addRect(visible)
                    }
                    .fill(.black.opacity(0.45), style: FillStyle(eoFill: true))
                    .allowsHitTesting(false)

                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(.white, lineWidth: 2)
                        .frame(width: visible.width, height: visible.height)
                        .offset(x: visible.minX, y: visible.minY)
                        .allowsHitTesting(false)
                }

                HStack {
                    Label("Click the video to aim this zoom", systemImage: "scope")
                    Spacer()
                    Button("Delete Zoom", role: .destructive, action: editor.removeSelectedZoom)
                        .keyboardShortcut(.delete, modifiers: [])
                    Button("Done") { editor.selectedZoom = nil }
                        .keyboardShortcut(.escape, modifiers: [])
                }
                .font(.callout)
                .padding(8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .padding(10)
            }
        }
    }
}
