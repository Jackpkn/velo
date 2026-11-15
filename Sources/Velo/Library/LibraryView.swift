import AVFoundation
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
        _player = StateObject(wrappedValue: PlayerModel(recording: recording))
    }

    var body: some View {
        VStack(spacing: 14) {
            PlayerView(player: player.player)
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
                if !player.trim.isFullRange {
                    Button("Reset Trim") { player.trim.reset() }
                        .buttonStyle(.link)
                }

                Spacer()

                if player.canAutoZoom {
                    zoomControls
                    Divider().frame(height: 18)
                }
                exportButton
            }
        }
    }

    private var zoomControls: some View {
        HStack(spacing: 8) {
            Toggle(isOn: $player.autoZoom) {
                Label("Auto-zoom", systemImage: "plus.magnifyingglass")
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .help("Zooms in on each of your \(player.clickCount) clicks. The preview updates live.")

            Picker("Zoom level", selection: $player.zoomScale) {
                ForEach(ZoomSettings.supportedScales, id: \.self) { scale in
                    Text(scale.formatted(.number.precision(.fractionLength(0...1))) + "×").tag(scale)
                }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(!player.autoZoom)
        }
    }

    private var exportTitle: String? {
        switch (player.trim.canTrim, player.zoomTimeline != nil) {
        case (true, true): "Export Trimmed + Zoom"
        case (true, false): "Save Trimmed Copy"
        case (false, true): "Export with Zoom"
        case (false, false): nil
        }
    }

    private var exportButton: some View {
        Button {
            let zoom = player.zoomTimeline?.settings
            Task { await model.exportCopy(of: recording, range: player.trim, zoom: zoom) }
        } label: {
            if model.isExporting {
                ProgressView().controlSize(.small)
            } else {
                Label(exportTitle ?? "Export", systemImage: "square.and.arrow.down")
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(exportTitle == nil || model.isExporting)
        .help("Saves a new video. The original stays untouched.")
    }
}
