import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VeloCore

/// Right-hand panel of the editor: zoom, background, overlays, cursor, captions, AI agent, export & share.
struct InspectorView: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var library: LibraryModel
    @ObservedObject var captions: CaptionsModel
    @ViewState private var agentGoal = ""
    @ViewState private var showMCPHelp = false

    var body: some View {
        Form {
            // Audio recordings have no picture: only timeline cuts/speed, audio, captions, AI prompt and export apply.
            if !editor.recording.isAudioOnly {
                framingAndTimelineSection
                zoomSection
                backgroundSection
                if editor.hasSeparateCameraTrack {
                    cameraLayerSection
                }
                annotationsSection
                cursorSection
            } else {
                cutsAndSpeedSection
            }
            audioPolishSection
            chaptersSection
            CaptionsSection(editor: editor, captions: captions)
            agentSection
            exportSection
        }
        .formStyle(.grouped)
        .frame(width: 300)
    }

    // MARK: - Framing, Cuts & Speed

    @ViewBuilder
    private var framingAndTimelineSection: some View {
        Section("Canvas & Speed") {
            Picker("Aspect ratio", selection: $editor.settings.aspectRatio) {
                ForEach(AspectRatioPreset.allCases) { preset in
                    Text(preset.label).tag(preset)
                }
            }
            speedAndCutControls
        }
    }

    @ViewBuilder
    private var cutsAndSpeedSection: some View {
        Section("Cuts & Speed") {
            speedAndCutControls
        }
    }

    @ViewBuilder
    private var speedAndCutControls: some View {
        Picker("Playback speed", selection: $editor.settings.globalSpeed) {
            Text("0.75×").tag(0.75)
            Text("1×").tag(1.0)
            Text("1.25×").tag(1.25)
            Text("1.5×").tag(1.5)
            Text("2×").tag(2.0)
        }

        HStack(spacing: 6) {
            Button {
                Task {
                    let count = await editor.autoDetectSilences(transcript: captions.transcript)
                    library.notice = count > 0 ? "Cut \(count) silent pause\(count == 1 ? "" : "s")" : "No long pauses found"
                }
            } label: {
                Label("Drop Silences", systemImage: "waveform.badge.minus")
                    .frame(maxWidth: .infinity)
            }
            .help("Finds silent pauses via speech transcript or audio levels and cuts them out non-destructively.")

            Button {
                editor.autoDetectSpeedups(transcript: captions.transcript)
                let count = editor.settings.speedSegments.count
                library.notice = count > 0 ? "Sped up \(count) idle gap\(count == 1 ? "" : "s")" : "No long idle gaps found"
            } label: {
                Label("Auto-Speed Idle", systemImage: "forward.fill")
                    .frame(maxWidth: .infinity)
            }
            .help("Speeds up idle pauses between clicks & speech at 2.5×.")
        }
        .controlSize(.small)

        if !editor.settings.cutRanges.isEmpty {
            HStack {
                Text("\(editor.settings.cutRanges.count) cut span\(editor.settings.cutRanges.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear Cuts") { editor.clearCuts() }
                    .controlSize(.small)
            }
        }
        if !editor.settings.speedSegments.isEmpty {
            HStack {
                Text("\(editor.settings.speedSegments.count) speed ramp\(editor.settings.speedSegments.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Reset Ramps") { editor.settings.speedSegments.removeAll() }
                    .controlSize(.small)
            }
        }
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
                LabeledContent("3D Tilt") {
                    Slider(value: $editor.settings.background.tilt3D, in: 0...1)
                }

                HStack {
                    Button("Choose Image…") { pickBackgroundImage() }
                    if let path = editor.settings.background.customImagePath {
                        Spacer()
                        Text(URL(fileURLWithPath: path).lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Button {
                            editor.settings.background.customImagePath = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .controlSize(.small)

                if editor.settings.background.customImagePath != nil {
                    LabeledContent("Image blur") {
                        Slider(value: $editor.settings.background.customImageBlur, in: 0...24)
                    }
                }
            }
        }
    }

    private func pickBackgroundImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            editor.settings.background.customImagePath = url.path
        }
    }

    private func swatch(_ preset: BackdropStyle.Preset) -> some View {
        let selected = editor.settings.background.customImagePath == nil
            && editor.settings.background.presetID == preset.id
        let colors = preset.colors.map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
        return Circle()
            .fill(LinearGradient(colors: colors.count > 1 ? colors : colors + colors,
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 24, height: 24)
            .overlay(Circle().strokeBorder(selected ? Color.accentColor : .primary.opacity(0.15), lineWidth: selected ? 2.5 : 1))
            .contentShape(Circle())
            .onTapGesture {
                editor.settings.background.customImagePath = nil
                editor.settings.background.presetID = preset.id
            }
            .help(preset.name)
            .accessibilityLabel(preset.name)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - Overlays

    private static let annotationColors: [RGBAColor] = [
        RGBAColor(red: 1.0, green: 0.23, blue: 0.19),
        RGBAColor(red: 1.0, green: 0.80, blue: 0.0),
        RGBAColor(red: 0.04, green: 0.52, blue: 1.0),
        RGBAColor(red: 0.19, green: 0.82, blue: 0.35),
        RGBAColor(red: 0.12, green: 0.12, blue: 0.14),
    ]

    private var annotationsSection: some View {
        Section("Overlays") {
            HStack(spacing: 6) {
                ForEach(AnnotationOverlay.Kind.allCases) { kind in
                    Button {
                        editor.addAnnotation(kind)
                    } label: {
                        Label(kind.label, systemImage: kind.symbolName)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .controlSize(.small)

            Button {
                Task {
                    let count = await editor.scanAndBlurSecrets()
                    library.notice = count > 0
                        ? "Auto-blurred \(count) detected secret\(count == 1 ? "" : "s")"
                        : "No API keys, tokens, or emails detected"
                }
            } label: {
                if editor.isScanningSecrets {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Auto-Blur Secrets & PII", systemImage: "eye.slash.fill")
                        .frame(maxWidth: .infinity)
                }
            }
            .controlSize(.small)
            .disabled(editor.isScanningSecrets)
            .help("Uses on-device Vision OCR to detect API keys, JWTs, credentials, and emails, then applies timed blur redactions.")

            ForEach(editor.settings.annotations) { item in
                HStack {
                    Button {
                        editor.selectedAnnotation = (editor.selectedAnnotation == item.id) ? nil : item.id
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: item.kind.symbolName)
                                .foregroundStyle(editor.selectedAnnotation == item.id ? Color.accentColor : .secondary)
                            Text(annotationSummary(item))
                                .lineLimit(1)
                            Spacer()
                            Text("\(DurationFormatter.string(seconds: item.start))–\(DurationFormatter.string(seconds: item.end))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button(role: .destructive) {
                        editor.removeAnnotation(item.id)
                    } label: {
                        Image(systemName: "trash").font(.caption)
                    }
                    .buttonStyle(.plain)
                }
            }

            if let selected = editor.selectedAnnotationItem {
                annotationEditor(selected)
            }
        }
    }

    private func annotationSummary(_ item: AnnotationOverlay) -> String {
        item.kind == .text && !item.text.isEmpty ? "“\(item.text)”" : item.kind.label
    }

    @ViewBuilder
    private func annotationEditor(_ item: AnnotationOverlay) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if item.kind == .text {
                TextField("Text", text: Binding(
                    get: { editor.selectedAnnotationItem?.text ?? item.text },
                    set: { text in editor.updateAnnotation(item.id) { $0.text = text } }
                ))
            }

            if item.kind != .blur {
                HStack(spacing: 8) {
                    Text("Color").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    ForEach(Self.annotationColors, id: \.hex) { swatchColor in
                        Circle()
                            .fill(Color(red: swatchColor.red, green: swatchColor.green, blue: swatchColor.blue))
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(
                                item.color == swatchColor ? Color.accentColor : .primary.opacity(0.2),
                                lineWidth: item.color == swatchColor ? 2 : 1
                            ))
                            .onTapGesture {
                                editor.updateAnnotation(item.id) { $0.color = swatchColor }
                            }
                    }
                }
            }

            LabeledContent("Start (\(DurationFormatter.string(seconds: item.start)))") {
                Slider(value: Binding(
                    get: { editor.selectedAnnotationItem?.start ?? item.start },
                    set: { val in
                        editor.updateAnnotation(item.id) {
                            $0.start = min(val, $0.end - 0.1)
                        }
                    }
                ), in: 0...max(0.5, editor.duration))
            }
            .font(.caption)

            LabeledContent("End (\(DurationFormatter.string(seconds: item.end)))") {
                Slider(value: Binding(
                    get: { editor.selectedAnnotationItem?.end ?? item.end },
                    set: { val in
                        editor.updateAnnotation(item.id) {
                            $0.end = max(val, $0.start + 0.1)
                        }
                    }
                ), in: 0...max(0.5, editor.duration))
            }
            .font(.caption)
        }
        .padding(.top, 4)
    }

    // MARK: - AI Agent & MCP

    private var agentSection: some View {
        Section {
            TextField("Optional task / bug prompt…", text: $agentGoal)
            Button {
                let goal = agentGoal
                Task { await library.copyAgentPrompt(editor, goal: goal) }
            } label: {
                Label("Copy Agent Prompt", systemImage: "sparkles")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.small)

            Button {
                showMCPHelp = true
            } label: {
                Label("MCP Server Setup", systemImage: "terminal")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.small)
            .popover(isPresented: $showMCPHelp) { mcpSetupPopover }
        } header: {
            Text("Ship with AI Agent")
        } footer: {
            Text(agentFooter).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var agentFooter: String {
        let clicks = editor.log?.events.count ?? 0
        let apps = Set(editor.log?.contextTimeline.map(\.appName) ?? []).count
        return "\(clicks) click\(clicks == 1 ? "" : "s"), \(apps) app context\(apps == 1 ? "" : "s"). Extracts keyframes & URLs for Claude, Cursor, Codex, or Antigravity."
    }

    private var mcpSetupPopover: some View {
        let configSnippet = """
        {
          "mcpServers": {
            "velo": {
              "command": "/Applications/Velo.app/Contents/MacOS/velo-mcp"
            }
          }
        }
        """
        return VStack(alignment: .leading, spacing: 10) {
            Text("Velo MCP Server").font(.headline)
            Text("Add this stdio MCP server to Claude Desktop, Claude Code, Cursor, or Antigravity to expose your Velo library, transcripts, and agent prompts:")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(configSnippet)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
            HStack {
                Spacer()
                Button("Copy Config") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(configSnippet, forType: .string)
                    library.notice = "MCP config copied"
                    showMCPHelp = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 380)
    }

    // MARK: - Camera Layer (separate .cam.mp4)

    private var cameraLayerSection: some View {
        Section("Camera Layer") {
            Picker("Layout", selection: $editor.settings.cameraLayer.layout) {
                ForEach(CameraLayerStyle.Layout.allCases) { layout in
                    Text(layout.label).tag(layout)
                }
            }
            if editor.settings.cameraLayer.layout == .cornerBubble {
                LabeledContent("Size") {
                    Slider(value: $editor.settings.cameraLayer.sizeFraction, in: 0.14...0.36)
                }
                HStack(spacing: 6) {
                    Text("Corner").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Bottom Left") {
                        editor.settings.cameraLayer.normalizedX = 0.14
                        editor.settings.cameraLayer.normalizedY = 0.80
                    }
                    Button("Bottom Right") {
                        editor.settings.cameraLayer.normalizedX = 0.86
                        editor.settings.cameraLayer.normalizedY = 0.80
                    }
                    Button("Top Right") {
                        editor.settings.cameraLayer.normalizedX = 0.86
                        editor.settings.cameraLayer.normalizedY = 0.20
                    }
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: - Audio Polish

    private var audioPolishSection: some View {
        Section("Audio Enhancement") {
            Toggle("Voice isolation", isOn: $editor.settings.audio.voiceIsolation)
                .help("Applies a high-pass filter & soft noise gate to reduce room noise during export.")
            Toggle("Normalize loudness", isOn: $editor.settings.audio.loudnessNormalize)
                .help("Levels speech volume to a consistent broadcast loudness target on export.")
            Toggle("Auto-duck system audio", isOn: $editor.settings.audio.autoDuckSystemAudio)
                .help("Automatically lowers background system sound whenever you speak on mic.")
        }
    }

    // MARK: - Chapters

    private var chaptersSection: some View {
        Section("Chapters") {
            HStack(spacing: 6) {
                Button {
                    editor.addChapter()
                } label: {
                    Label("Mark at Playhead", systemImage: "bookmark")
                        .frame(maxWidth: .infinity)
                }
                Button {
                    let count = editor.generateAutoChapters(transcript: captions.transcript)
                    library.notice = count > 0 ? "Generated \(count) chapter\(count == 1 ? "" : "s")" : "No window transitions to split"
                } label: {
                    Label("Auto-Chapters", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }
            }
            .controlSize(.small)

            ForEach(editor.effectiveChapters) { chapter in
                HStack(spacing: 6) {
                    Button {
                        editor.seek(to: chapter.time)
                    } label: {
                        Text(DurationFormatter.string(seconds: chapter.time))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)

                    TextField("Title", text: Binding(
                        get: { chapter.title },
                        set: { editor.updateChapter(chapter.id, title: $0) }
                    ))
                    .textFieldStyle(.plain)
                    .font(.callout)

                    Button(role: .destructive) {
                        editor.removeChapter(chapter.id)
                    } label: {
                        Image(systemName: "trash").font(.caption).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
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
                    Toggle("Cursor motion blur", isOn: $editor.settings.cursor.motionBlur)
                }
            }
            if !(editor.log?.keystrokes.isEmpty ?? true) {
                Toggle("Show keystrokes HUD", isOn: $editor.settings.cursor.showKeystrokes)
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
                    case .stitching: ProgressView("Combining clips…").controlSize(.small)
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

            if !editor.recording.isAudioOnly {
                HStack(spacing: 6) {
                    Button {
                        Task { await library.exportGIF(editor) }
                    } label: {
                        Label("Export GIF", systemImage: "photo.on.rectangle.angled")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(library.isBusy)

                    Button {
                        let title = RecordingTitleGenerator.suggestTitle(log: editor.log, transcript: captions.transcript)
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(title, forType: .string)
                        library.notice = "Copied title: \(title)"
                    } label: {
                        Label("Suggest Title", systemImage: "text.badge.star")
                            .frame(maxWidth: .infinity)
                    }
                }
                .controlSize(.small)
            }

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
