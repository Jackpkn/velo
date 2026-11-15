import SwiftUI
import VeloCore

/// Interactive overlay drawn above the player when an annotation overlay is
/// selected, so the user can drag or resize boxes, blurs, arrows, and text labels.
struct AnnotationPositionOverlay: View {
    @ObservedObject var editor: EditorModel
    @ViewState private var dragAnchor: AnnotationOverlay? = nil

    var body: some View {
        GeometryReader { geometry in
            let video = VideoLayout.fittedRect(content: editor.videoSize, in: geometry.size)
            if let item = editor.selectedAnnotationItem, video.width > 0, video.height > 0 {
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())

                    overlayHandles(for: item, in: video)

                    HStack {
                        Label("Drag handles on the video to position", systemImage: item.kind.symbolName)
                        Spacer()
                        Button("Delete", role: .destructive) { editor.removeAnnotation(item.id) }
                            .keyboardShortcut(.delete, modifiers: [])
                        Button("Done") { editor.selectedAnnotation = nil }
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

    @ViewBuilder
    private func overlayHandles(for item: AnnotationOverlay, in video: CGRect) -> some View {
        switch item.kind {
        case .box, .blur:
            let rect = CGRect(
                x: video.minX + item.x * video.width,
                y: video.minY + item.y * video.height,
                width: max(20, item.width * video.width),
                height: max(20, item.height * video.height)
            )
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(.white, style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
                .background(Color.accentColor.opacity(0.08))
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if dragAnchor == nil { dragAnchor = item }
                            guard let anchor = dragAnchor else { return }
                            let dx = Double(value.translation.width / video.width)
                            let dy = Double(value.translation.height / video.height)
                            editor.updateAnnotation(item.id) {
                                $0.x = min(max(anchor.x + dx, 0), max(0, 1 - $0.width))
                                $0.y = min(max(anchor.y + dy, 0), max(0, 1 - $0.height))
                            }
                        }
                        .onEnded { _ in dragAnchor = nil }
                )

            handleDot(at: CGPoint(x: rect.maxX, y: rect.maxY))
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if dragAnchor == nil { dragAnchor = item }
                            guard let anchor = dragAnchor else { return }
                            let dw = Double(value.translation.width / video.width)
                            let dh = Double(value.translation.height / video.height)
                            editor.updateAnnotation(item.id) {
                                $0.width = min(max(anchor.width + dw, 0.04), 1 - $0.x)
                                $0.height = min(max(anchor.height + dh, 0.04), 1 - $0.y)
                            }
                        }
                        .onEnded { _ in dragAnchor = nil }
                )

        case .arrow:
            let tail = CGPoint(x: video.minX + item.x * video.width, y: video.minY + item.y * video.height)
            let tip = CGPoint(x: video.minX + item.width * video.width, y: video.minY + item.height * video.height)

            handleDot(at: tail, tint: .white)
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if dragAnchor == nil { dragAnchor = item }
                            guard let anchor = dragAnchor else { return }
                            let dx = Double(value.translation.width / video.width)
                            let dy = Double(value.translation.height / video.height)
                            editor.updateAnnotation(item.id) {
                                $0.x = min(max(anchor.x + dx, 0), 1)
                                $0.y = min(max(anchor.y + dy, 0), 1)
                            }
                        }
                        .onEnded { _ in dragAnchor = nil }
                )

            handleDot(at: tip, tint: .yellow)
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if dragAnchor == nil { dragAnchor = item }
                            guard let anchor = dragAnchor else { return }
                            let dx = Double(value.translation.width / video.width)
                            let dy = Double(value.translation.height / video.height)
                            editor.updateAnnotation(item.id) {
                                $0.width = min(max(anchor.width + dx, 0), 1)
                                $0.height = min(max(anchor.height + dy, 0), 1)
                            }
                        }
                        .onEnded { _ in dragAnchor = nil }
                )

        case .text:
            let center = CGPoint(x: video.minX + item.x * video.width, y: video.minY + item.y * video.height)
            handleDot(at: center, tint: .accentColor)
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if dragAnchor == nil { dragAnchor = item }
                            guard let anchor = dragAnchor else { return }
                            let dx = Double(value.translation.width / video.width)
                            let dy = Double(value.translation.height / video.height)
                            editor.updateAnnotation(item.id) {
                                $0.x = min(max(anchor.x + dx, 0.02), 0.98)
                                $0.y = min(max(anchor.y + dy, 0.02), 0.98)
                            }
                        }
                        .onEnded { _ in dragAnchor = nil }
                )
        }
    }

    private func handleDot(at point: CGPoint, tint: Color = .accentColor) -> some View {
        Circle()
            .fill(tint)
            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
            .frame(width: 14, height: 14)
            .shadow(radius: 2)
            .position(point)
    }
}
