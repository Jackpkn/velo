import AVKit
import SwiftUI
import VeloCore

struct LibraryView: View {
    @ObservedObject var model: LibraryModel
    let newRecording: () -> Void

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selection) {
                ForEach(model.recordings) { recording in
                    RecordingRow(recording: recording, model: model)
                        .tag(recording.id)
                        .contextMenu { contextMenu(for: recording) }
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 280)
            .overlay {
                if model.recordings.isEmpty {
                    ContentUnavailableView(
                        "No Recordings Yet",
                        systemImage: "record.circle",
                        description: Text("Press ⌥⇧R anywhere to start recording.")
                    )
                }
            }
        } detail: {
            if let recording = model.selectedRecording {
                RecordingDetailView(recording: recording, model: model)
                    .id(recording.id)
            } else {
                ContentUnavailableView("Select a Recording", systemImage: "play.rectangle")
            }
        }
        .toolbar {
            ToolbarItem {
                Button(action: newRecording) {
                    Label("New Recording", systemImage: "record.circle")
                }
                .help("New Recording")
            }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }),
            presenting: model.errorMessage
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
        .frame(minWidth: 860, minHeight: 520)
    }

    @ViewBuilder
    private func contextMenu(for recording: Recording) -> some View {
        Button("Copy Video") { model.copyToPasteboard(recording) }
        Button("Show in Finder") { model.revealInFinder(recording) }
        Divider()
        Button("Move to Trash", role: .destructive) { model.delete(recording) }
    }
}

private struct RecordingRow: View {
    let recording: Recording
    let model: LibraryModel
    @ViewState private var thumbnail: NSImage? = nil

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "video").foregroundStyle(.secondary)
                }
            }
            .frame(width: 72, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(recording.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(ByteCountFormatter.string(fromByteCount: recording.fileSize, countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .task(id: recording.id) { thumbnail = await model.thumbnail(for: recording) }
    }
}

private struct RecordingDetailView: View {
    let recording: Recording
    @ObservedObject var model: LibraryModel
    @StateObject private var player: PlayerModel
    @ViewState private var copied = false

    init(recording: Recording, model: LibraryModel) {
        self.recording = recording
        self.model = model
        _player = StateObject(wrappedValue: PlayerModel(url: recording.url))
    }

    var body: some View {
        VStack(spacing: 14) {
            VideoPlayer(player: player.player)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if player.duration > 0 {
                trimControls
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(recording.title).font(.headline).lineLimit(1)
                    Text("\(DurationFormatter.string(seconds: player.duration)) · \(ByteCountFormatter.string(fromByteCount: recording.fileSize, countStyle: .file))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    model.copyToPasteboard(recording)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy Video", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .help("Copy the file, then paste into Slack, Mail, Messages…")

                Button { model.revealInFinder(recording) } label: {
                    Label("Show in Finder", systemImage: "folder")
                }
                Button(role: .destructive) { model.delete(recording) } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .padding(16)
        .onDisappear { player.invalidate() }
    }

    private var trimControls: some View {
        VStack(spacing: 8) {
            TrimSlider(
                range: $player.trim,
                currentTime: player.currentTime,
                onScrub: player.seek(to:)
            )
            HStack {
                Button { player.togglePlayback() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                }
                .keyboardShortcut(.space, modifiers: [])
                Text("\(DurationFormatter.string(seconds: player.trim.start)) – \(DurationFormatter.string(seconds: player.trim.end))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                if !player.trim.isFullRange {
                    Button("Reset") { player.trim.reset() }
                }
                Button {
                    Task { await model.saveTrimmedCopy(of: recording, range: player.trim) }
                } label: {
                    if model.isExporting {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Save Trimmed Copy", systemImage: "scissors")
                    }
                }
                .disabled(!player.trim.canTrim || model.isExporting)
            }
        }
    }
}
