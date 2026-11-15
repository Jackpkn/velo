import SwiftUI
import VeloCore

/// Owns the per-recording models so SwiftUI creates them exactly once.
@MainActor
final class EditorSession: ObservableObject {
    let editor: EditorModel
    let captions: CaptionsModel

    init(recording: Recording) {
        editor = EditorModel(recording: recording)
        captions = CaptionsModel(editor: editor)
    }
}

/// Library detail: player, timeline and inspector for one recording.
struct EditorView: View {
    let recording: Recording
    @ObservedObject var library: LibraryModel
    @StateObject private var session: EditorSession

    init(recording: Recording, library: LibraryModel) {
        self.recording = recording
        self.library = library
        _session = StateObject(wrappedValue: EditorSession(recording: recording))
    }

    var body: some View {
        EditorContent(recording: recording, library: library, editor: session.editor, captions: session.captions)
            .onDisappear { session.editor.invalidate() }
    }
}

private struct EditorContent: View {
    let recording: Recording
    @ObservedObject var library: LibraryModel
    @ObservedObject var editor: EditorModel
    @ObservedObject var captions: CaptionsModel
    @ViewState private var copied = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 12) {
                header
                ZStack {
                    PlayerView(player: editor.player)
                    if recording.isAudioOnly {
                        Image(systemName: "waveform")
                            .font(.system(size: 72, weight: .light))
                            .foregroundStyle(.white.opacity(0.35))
                            .allowsHitTesting(false)
                    }
                    if editor.selectedZoom != nil {
                        ZoomAimOverlay(editor: editor)
                    } else if editor.selectedAnnotation != nil {
                        AnnotationPositionOverlay(editor: editor)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                transport
                TimelineView(editor: editor, showsZoomLane: !recording.isAudioOnly)
            }
            .padding(16)

            Divider()
            InspectorView(editor: editor, library: library, captions: captions)
        }
        .overlay(alignment: .top) { noticeToast }
        .onChange(of: editor.videoSize) { captions.renderOverlaysIfNeeded() }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(recording.title).font(.headline).lineLimit(1)
                Text("\(DurationFormatter.string(seconds: editor.duration)) · \(ByteCountFormatter.string(fromByteCount: recording.fileSize, countStyle: .file))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if editor.hasEdits {
                Button {
                    Task { await library.exportEdited(editor) }
                } label: {
                    Label("Export Edited", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .disabled(library.isBusy)
                .help("Render and save a new file with your trim, zoom, background, overlays, and cursor edits")
            }
            Button {
                Task { await library.copyAgentPrompt(editor) }
            } label: {
                Label("Copy Agent Prompt", systemImage: "sparkles")
            }
            .help("Copy structured prompt with clicks, URLs, transcript & keyframe screenshots for any AI agent")
            Button {
                Task {
                    guard await library.copyVideo(editor) else { return }
                    copied = true
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } label: {
                Label(copied ? "Copied" : (editor.hasEdits ? "Copy Edited Video" : "Copy Video"), systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .disabled(library.isBusy)
            .help(editor.hasEdits ? "Export edits and copy the edited file to paste into Slack, Mail, Messages…" : "Copy the video file, then paste into Slack, Mail, Messages…")
            Button { library.revealInFinder(recording) } label: {
                Label("Show in Finder", systemImage: "folder")
            }
            Button(role: .destructive) { library.delete(recording) } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .labelStyle(.titleAndIcon)
        .controlSize(.small)
    }

    private var transport: some View {
        HStack(spacing: 12) {
            Button(action: editor.togglePlayback) {
                Image(systemName: editor.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 18)
            }
            .keyboardShortcut(.space, modifiers: [])

            Text("\(DurationFormatter.string(seconds: editor.currentTime)) / \(DurationFormatter.string(seconds: editor.duration))")
                .font(.callout.monospacedDigit())

            if !editor.trim.isFullRange {
                Text("Trimmed to \(DurationFormatter.string(seconds: editor.trim.length))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Reset Trim") { editor.trim = TrimRange(duration: editor.duration) }
                    .buttonStyle(.link)
                    .font(.caption)
            }
            Spacer()
            if !recording.isAudioOnly {
                Button {
                    editor.addZoom()
                } label: {
                    Label("Add Zoom", systemImage: "plus.magnifyingglass")
                }
                .controlSize(.small)
                .help("Add a zoom at the playhead (or double-click the zoom lane)")
            }
        }
    }

    @ViewBuilder
    private var noticeToast: some View {
        if let notice = library.notice {
            Label(notice, systemImage: "checkmark.circle.fill")
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: notice) {
                    try? await Task.sleep(for: .seconds(2))
                    library.notice = nil
                }
        }
    }
}
