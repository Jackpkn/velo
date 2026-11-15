import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeloCore

/// Transcript + captions for the recording open in the editor.
@MainActor
final class CaptionsModel: ObservableObject {
    enum State: Equatable {
        case idle
        case working(TranscriptionProgress)
        case failed(String)
    }

    @Published private(set) var transcript: Transcript?
    @Published private(set) var cues: [CaptionCue] = []
    @Published private(set) var state: State = .idle

    private unowned let editor: EditorModel
    private var job: Task<Void, Never>?
    private var renderedFor: (CGSize, Double)?

    init(editor: EditorModel) {
        self.editor = editor
        if let saved = try? Transcript.read(from: Transcript.sidecarURL(for: editor.recording.url)) {
            apply(saved)
        }
    }

    var isWorking: Bool {
        if case .working = state { return true }
        return false
    }

    func generate() {
        guard !isWorking else { return }
        state = .working(TranscriptionProgress(phase: .extractingAudio, fraction: 0))
        let url = editor.recording.url
        job = Task {
            do {
                let transcript = try await TranscriptionService().transcribe(videoURL: url) { progress in
                    Task { @MainActor in
                        if self.isWorking { self.state = .working(progress) }
                    }
                }
                try? transcript.write(to: Transcript.sidecarURL(for: url))
                apply(transcript)
                state = .idle
                if !cues.isEmpty { editor.settings.captions.burnIn = true }
            } catch is CancellationError {
                state = .idle
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        job?.cancel()
    }

    private func apply(_ transcript: Transcript) {
        self.transcript = transcript
        cues = CaptionBuilder().cues(for: transcript)
        renderedFor = nil
        renderOverlaysIfNeeded()
    }

    /// Re-renders caption bitmaps when the video size or caption style changes.
    func renderOverlaysIfNeeded() {
        let size = editor.videoSize
        let scale = editor.settings.captions.fontScale
        guard size.width > 0 else { return }
        if let renderedFor, renderedFor.0 == size, renderedFor.1 == scale { return }
        renderedFor = (size, scale)
        let style = editor.settings.captions
        editor.captionOverlays = cues.compactMap { cue in
            CaptionRenderer.image(lines: cue.lines, frameSize: size, style: style)
                .map { CaptionOverlay(start: cue.start, end: cue.end, image: $0) }
        }
    }

    // MARK: - Export

    func copyText() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcript?.plainText ?? "", forType: .string)
    }

    func saveSubtitles(_ format: SubtitleFormat) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = editor.recording.title + "." + format.fileExtension
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SubtitleFormatter.string(for: cues, format: format).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            state = .failed("Couldn't save subtitles: \(error.localizedDescription)")
        }
    }
}

struct CaptionsSection: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var captions: CaptionsModel

    var body: some View {
        Section {
            switch captions.state {
            case .working(let progress):
                HStack {
                    ProgressView(label(for: progress.phase), value: progress.fraction).controlSize(.small)
                    Button("Cancel", action: captions.cancel).controlSize(.small)
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
            case .idle:
                EmptyView()
            }

            if captions.transcript == nil {
                Button {
                    captions.generate()
                } label: {
                    Label("Generate Captions", systemImage: "captions.bubble").frame(maxWidth: .infinity)
                }
                .disabled(captions.isWorking)
            } else if captions.cues.isEmpty {
                Text("No speech was found in this recording.").foregroundStyle(.secondary)
            } else {
                Toggle("Show in video", isOn: $editor.settings.captions.burnIn)
                LabeledContent("Size") {
                    Slider(value: $editor.settings.captions.fontScale, in: 0.03...0.07)
                }
                HStack {
                    Menu("Save Subtitles") {
                        ForEach(SubtitleFormat.allCases, id: \.self) { format in
                            Button(format.displayName) { captions.saveSubtitles(format) }
                        }
                    }
                    .fixedSize()
                    Spacer()
                    Button("Copy Text", action: captions.copyText)
                }
                .controlSize(.small)

                DisclosureGroup("Transcript") {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(captions.cues.enumerated()), id: \.offset) { _, cue in
                                let isCut = editor.settings.cutRanges.contains {
                                    cue.start >= $0.start - 0.05 && cue.end <= $0.end + 0.05
                                }
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Button {
                                        editor.seek(to: cue.start)
                                    } label: {
                                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                                            Text(DurationFormatter.string(seconds: cue.start))
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                            Text(cue.text)
                                                .font(.callout)
                                                .strikethrough(isCut)
                                                .foregroundStyle(isCut ? .secondary : .primary)
                                                .multilineTextAlignment(.leading)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        if isCut {
                                            if let match = editor.settings.cutRanges.first(where: {
                                                cue.start >= $0.start - 0.05 && cue.end <= $0.end + 0.05
                                            }) {
                                                editor.removeCut(match.id)
                                            }
                                        } else {
                                            editor.addCut(start: cue.start, end: cue.end)
                                        }
                                    } label: {
                                        Image(systemName: isCut ? "arrow.uturn.backward" : "scissors")
                                            .font(.caption)
                                            .foregroundStyle(isCut ? Color.accentColor : Color.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help(isCut ? "Restore phrase" : "Cut phrase from video")
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 200)
                }

                Button("Regenerate", action: captions.generate)
                    .controlSize(.small)
                    .disabled(captions.isWorking)
            }
        } header: {
            Text("Captions")
        } footer: {
            Text("Transcribed on your Mac. Audio never leaves it.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: editor.settings.captions.fontScale) { captions.renderOverlaysIfNeeded() }
        .onChange(of: editor.videoSize) { captions.renderOverlaysIfNeeded() }
    }

    private func label(for phase: TranscriptionProgress.Phase) -> String {
        switch phase {
        case .extractingAudio: "Reading audio…"
        case .downloadingModel: "Downloading speech model…"
        case .transcribing: "Transcribing…"
        }
    }
}
