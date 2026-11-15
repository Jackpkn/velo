import SwiftUI
import VeloCore

struct LibraryView: View {
    @ObservedObject var model: LibraryModel
    let newRecording: () -> Void
    @ViewState private var showStitchSheet = false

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
                EditorView(recording: recording, library: model)
                    .id(recording.id)
            } else {
                ContentUnavailableView("Select a Recording", systemImage: "play.rectangle")
            }
        }
        .toolbar {
            ToolbarItem {
                Button {
                    showStitchSheet = true
                } label: {
                    Label("Combine Clips", systemImage: "film.stack")
                }
                .disabled(model.recordings.count < 2 || model.isBusy)
                .help("Combine two or more recordings into one")
            }
            ToolbarItem {
                Button(action: newRecording) {
                    Label("New Recording", systemImage: "record.circle")
                }
                .help("New Recording")
            }
        }
        .sheet(isPresented: $showStitchSheet) {
            StitchClipsSheet(library: model) { showStitchSheet = false }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }),
            presenting: model.errorMessage
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
        .frame(minWidth: 1120, minHeight: 640)
    }

    @ViewBuilder
    private func contextMenu(for recording: Recording) -> some View {
        Button("Copy Video") { model.copyToPasteboard(recording) }
        Button("Show in Finder") { model.revealInFinder(recording) }
        if let record = model.shareRecord(for: recording) {
            Button("Copy Share Link") { model.copyLink(record.url) }
        }
        Divider()
        Button("Move to Trash", role: .destructive) { model.delete(recording) }
    }
}

private struct RecordingRow: View {
    let recording: Recording
    @ObservedObject var model: LibraryModel
    @ViewState private var thumbnail: NSImage? = nil

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: recording.isAudioOnly ? "waveform" : "video").foregroundStyle(.secondary)
                }
            }
            .frame(width: 72, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(recording.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(ByteCountFormatter.string(fromByteCount: recording.fileSize, countStyle: .file))
                    if model.hasSavedEdits(for: recording) {
                        Image(systemName: "slider.horizontal.3").help("Has unexported or saved edits")
                    }
                    if model.shareRecord(for: recording) != nil {
                        Image(systemName: "link").help("Shared")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .task(id: recording.id) { thumbnail = await model.thumbnail(for: recording) }
    }
}
