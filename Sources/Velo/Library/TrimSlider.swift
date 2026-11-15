import SwiftUI
import VeloCore

/// Timeline with draggable in/out handles and a playhead.
struct TrimSlider: View {
    @Binding var range: TrimRange
    let currentTime: Double
    let onScrub: (Double) -> Void

    static let handleWidth: CGFloat = 12
    private var handleWidth: CGFloat { Self.handleWidth }
    private let height: CGFloat = 36

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - handleWidth * 2)
            let startX = handleWidth + x(for: range.start, width: width)
            let endX = handleWidth + x(for: range.end, width: width)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.quaternary)
                    .contentShape(Rectangle())
                    .gesture(scrubGesture(width: width))

                // Selected region
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .background(Color.accentColor.opacity(0.18))
                    .frame(width: max(0, endX - startX))
                    .offset(x: startX)
                    .allowsHitTesting(false)

                // Playhead
                Rectangle()
                    .fill(.white)
                    .frame(width: 2, height: height + 6)
                    .shadow(radius: 1)
                    .offset(x: handleWidth + x(for: currentTime, width: width) - 1)
                    .allowsHitTesting(false)

                handle(systemName: "chevron.compact.left")
                    .offset(x: startX - handleWidth)
                    .gesture(handleGesture(width: width) { range.setStart($0); onScrub(range.start) })

                handle(systemName: "chevron.compact.right")
                    .offset(x: endX)
                    .gesture(handleGesture(width: width) { range.setEnd($0); onScrub(range.end) })
            }
            .coordinateSpace(name: "trim")
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Trim range")
        .accessibilityValue("\(DurationFormatter.string(seconds: range.start)) to \(DurationFormatter.string(seconds: range.end))")
    }

    private func handle(systemName: String) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(Color.accentColor)
            .frame(width: handleWidth, height: height)
            .overlay(Image(systemName: systemName).font(.caption.bold()).foregroundStyle(.white))
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
    }

    private func x(for seconds: Double, width: CGFloat) -> CGFloat {
        guard range.duration > 0 else { return 0 }
        return CGFloat(min(max(seconds / range.duration, 0), 1)) * width
    }

    private func seconds(atX x: CGFloat, width: CGFloat) -> Double {
        Double(min(max((x - handleWidth) / width, 0), 1)) * range.duration
    }

    private func handleGesture(width: CGFloat, update: @escaping (Double) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("trim"))
            .onChanged { update(seconds(atX: $0.location.x, width: width)) }
    }

    private func scrubGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("trim"))
            .onChanged { onScrub(seconds(atX: $0.location.x, width: width)) }
    }
}
