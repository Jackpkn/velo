import SwiftUI
import VeloCore

/// Sheet allowing the user to select and order 2+ clips from the library and stitch them.
struct StitchClipsSheet: View {
    @ObservedObject var library: LibraryModel
    let onDismiss: () -> Void

    @ViewState private var orderedSelection: [Recording] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Combine Clips").font(.headline)
                Text("Select at least two recordings in playback order. Audio-only and video clips can be stitched within their type.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Library").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    List(library.recordings) { rec in
                        let included = orderedSelection.contains(rec)
                        Button {
                            toggle(rec)
                        } label: {
                            HStack {
                                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(included ? Color.accentColor : .secondary)
                                Image(systemName: rec.isAudioOnly ? "waveform" : "video")
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(rec.title).lineLimit(1)
                                    Text(rec.createdAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.bordered)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Sequence (\(orderedSelection.count))")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    List {
                        ForEach(Array(orderedSelection.enumerated()), id: \.element.id) { index, rec in
                            HStack {
                                Text("\(index + 1).").foregroundStyle(.secondary).monospacedDigit()
                                Text(rec.title).lineLimit(1)
                                Spacer()
                                Button {
                                    move(index: index, delta: -1)
                                } label: {
                                    Image(systemName: "arrow.up")
                                }
                                .disabled(index == 0)

                                Button {
                                    move(index: index, delta: 1)
                                } label: {
                                    Image(systemName: "arrow.down")
                                }
                                .disabled(index == orderedSelection.count - 1)

                                Button {
                                    orderedSelection.remove(at: index)
                                } label: {
                                    Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listStyle(.bordered)
                }
            }
            .frame(height: 300)

            HStack {
                if hasMixedMediaTypes {
                    Label("Mix of audio and video will produce a video with blank frames during audio clips.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel, action: onDismiss)
                Button("Combine Clips") {
                    let clips = orderedSelection
                    onDismiss()
                    Task { await library.stitch(clips) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(orderedSelection.count < 2 || library.isBusy)
            }
        }
        .padding(18)
        .frame(width: 680)
    }

    private var hasMixedMediaTypes: Bool {
        let audioCount = orderedSelection.filter(\.isAudioOnly).count
        return audioCount > 0 && audioCount < orderedSelection.count
    }

    private func toggle(_ rec: Recording) {
        if let idx = orderedSelection.firstIndex(of: rec) {
            orderedSelection.remove(at: idx)
        } else {
            orderedSelection.append(rec)
        }
    }

    private func move(index: Int, delta: Int) {
        let target = index + delta
        guard orderedSelection.indices.contains(index), orderedSelection.indices.contains(target) else { return }
        orderedSelection.swapAt(index, target)
    }
}
