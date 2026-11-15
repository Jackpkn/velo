import SwiftUI
import VeloCore

/// Right-hand panel of the editor: zoom, background, cursor, captions, export & share.
struct InspectorView: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var library: LibraryModel
    @ObservedObject var captions: CaptionsModel

    var body: some View {
        Form {
            // Audio recordings have no picture: only captions and export apply.
            if !editor.recording.isAudioOnly {
                zoomSection
                backgroundSection
                cursorSection
            }
            CaptionsSection(editor: editor, captions: captions)
            exportSection
        }
        .formStyle(.grouped)
        .frame(width: 300)
    }

    // MARK: - Zoom

    private var zoomSection: some View {
        Section {
            Toggle("Zoom", isOn: $editor.settings.zoomEnabled)
            Picker("Zoom level", selection: $editor.settings.zoom.scale) {
                ForEach(ZoomSettings.supportedScales, id: \.self) { scale in
                    Text(scale.formatted(.number.precision(.fractionLength(0...1))) + "×").tag(scale)
                }
            }
            .disabled(!editor.settings.zoomEnabled)

            HStack {
                // Always available: adding a zoom turns zooming on.
                Button("Add at Playhead") { editor.addZoom() }
                Spacer()
                if editor.isZoomCustomized {
                    Button("Reset to Auto", action: editor.resetZoomsToAuto)
                        .help("Discard manual changes and plan zooms from your clicks again")
                }
            }
            .controlSize(.small)
        } header: {
            Text("Zoom")
        } footer: {
            Text(zoomFooter).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var zoomFooter: String {
        let count = editor.zoomSegments.count
        let origin = editor.isZoomCustomized ? "edited by you" : "planned from \(editor.log?.events.count ?? 0) clicks"
        return "\(count) zoom\(count == 1 ? "" : "s"), \(origin). Select one in the timeline to aim it."
    }

    // MARK: - Background

    private var backgroundSection: some View {
        Section("Background") {
            Toggle("Frame video", isOn: $editor.settings.background.enabled)
            if editor.settings.background.enabled {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 8), count: 8), spacing: 8) {
                    ForEach(BackdropStyle.presets) { preset in
                        swatch(preset)
                    }
                }
                .padding(.vertical, 2)
                LabeledContent("Padding") {
                    Slider(value: $editor.settings.background.padding, in: 0...0.2)
                }
                LabeledContent("Corners") {
                    Slider(value: $editor.settings.background.cornerRadius, in: 0...0.08)
                }
                Toggle("Shadow", isOn: $editor.settings.background.shadow)
            }
        }
    }

    private func swatch(_ preset: BackdropStyle.Preset) -> some View {
        let selected = editor.settings.background.presetID == preset.id
        let colors = preset.colors.map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
        return Circle()
            .fill(LinearGradient(colors: colors.count > 1 ? colors : colors + colors,
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 24, height: 24)
            .overlay(Circle().strokeBorder(selected ? Color.accentColor : .primary.opacity(0.15), lineWidth: selected ? 2.5 : 1))
            .contentShape(Circle())
            .onTapGesture { editor.settings.background.presetID = preset.id }
            .help(preset.name)
            .accessibilityLabel(preset.name)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - Cursor

    private var cursorSection: some View {
        Section {
            Toggle("Highlight clicks", isOn: $editor.settings.cursor.highlightClicks)
            if editor.hasCursorPath {
                Toggle("Smooth cursor", isOn: $editor.settings.cursor.renderCursor)
                if editor.settings.cursor.renderCursor {
                    LabeledContent("Size") {
                        Slider(value: $editor.settings.cursor.size, in: 0.75...3)
                    }
                    LabeledContent("Smoothness") {
                        Slider(value: $editor.settings.cursor.smoothing, in: 0...0.25)
                    }
                }
            }
        } header: {
            Text("Cursor")
        } footer: {
            if !editor.hasCursorPath {
                Text("Recordings made with this version of Velo can redraw the cursor.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if editor.settings.cursor.renderCursor, !(editor.log?.systemCursorHidden ?? false) {
                Text("This recording already shows the system cursor, so you'll see two. Record with “Smooth cursor” for the best result.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    // MARK: - Export & share

    private var exportSection: some View {
        Section("Export & Share") {
            if let activity = library.activity {
                HStack {
                    switch activity {
                    case .exporting(let p): ProgressView("Exporting…", value: p).controlSize(.small)
                    case .uploading(let p): ProgressView("Uploading…", value: p).controlSize(.small)
                    }
                    Button("Cancel", action: library.cancelCurrentJob).controlSize(.small)
                }
            }

            Button {
                Task { await library.exportEdited(editor) }
            } label: {
                Label(editor.recording.isAudioOnly ? "Export Audio" : "Export Video", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!editor.hasEdits || library.isBusy)
            .help(editor.hasEdits ? "Save a new video with your edits. The original stays untouched." : "Make an edit to export a new version")

            if let record = library.shareRecord(for: editor.recording) {
                HStack {
                    Button {
                        library.copyLink(record.url)
                    } label: {
                        Label("Copy Link", systemImage: "link")
                    }
                    Spacer()
                    Button("Stop Sharing", role: .destructive) {
                        Task { await library.stopSharing(editor.recording) }
                    }
                }
                .controlSize(.small)
            } else {
                Button {
                    library.share(editor)
                } label: {
                    Label(editor.hasEdits ? "Export & Share Link" : "Share Link", systemImage: "link")
                        .frame(maxWidth: .infinity)
                }
                .disabled(library.isBusy)
                .help(library.sharing.isConfigured
                      ? "Upload to your storage and copy a link"
                      : "Connect your storage in Settings first")
            }
        }
    }
}
