import AppKit
import SwiftUI
import VeloCore

/// The "New Recording" window: choose what to record, what to hide, and devices.
struct RecorderView: View {
    @ObservedObject var store: OptionsStore
    @ObservedObject var catalog: DeviceCatalog
    @ObservedObject var coordinator: RecordingCoordinator
    let openLibrary: () -> Void

    @ViewState private var showingAppPicker = false
    @ViewState private var showingTeleprompterEditor = false

    private var mode: CaptureMode { store.options.mode }

    var body: some View {
        VStack(spacing: 0) {
            SourcePicker(selection: $store.options.mode)
                .padding(.horizontal, 20)
                .padding(.top, 16)

            Form {
                Section { sourceDetail }

                if mode.supportsHidingApps {
                    hideSection
                }

                devicesSection
                qualitySection
            }
            .formStyle(.grouped)
            .frame(height: 540)

            footer
        }
        .frame(width: 440)
        .onChange(of: store.options.cameraEnabled) { coordinator.refreshCamera() }
        .onChange(of: store.options.cameraID) { coordinator.refreshCamera() }
        .onChange(of: store.options.autoFrameCamera) { coordinator.refreshCamera() }
        .onChange(of: store.options.mode) { coordinator.refreshCamera() }
        .task(id: store.options.mode) {
            if mode == .window { await catalog.refreshWindows() }
        }
    }

    // MARK: - Source

    @ViewBuilder
    private var sourceDetail: some View {
        switch mode {
        case .display:
            Picker("Display", selection: $store.options.displayID) {
                Text("Main display").tag(UInt32?.none)
                ForEach(catalog.displays) { Text($0.name).tag(Optional($0.id)) }
            }
        case .window:
            HStack {
                Picker("Window", selection: $store.options.windowID) {
                    Text("Choose a window…").tag(UInt32?.none)
                    ForEach(catalog.windows) { Text($0.name).lineLimit(1).tag(Optional($0.id)) }
                }
                Button {
                    Task { await catalog.refreshWindows() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refresh window list")
            }
            Text("Only this window is recorded, even if others cover it.")
                .font(.caption).foregroundStyle(.secondary)
        case .area:
            Text("After you press Record, drag to select the area to capture.")
                .foregroundStyle(.secondary)
        case .camera:
            devicePicker("Camera", selection: $store.options.cameraID, options: catalog.cameras)
            autoFrameToggle
            cameraEffectsRow
            Text("Your camera fills the whole video, in HD. Great for intros and updates.")
                .font(.caption).foregroundStyle(.secondary)
        case .audio:
            Text("Records your voice and/or Mac sound as an .m4a file. Captions and sharing work too.")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Hide while recording

    private var hideSection: some View {
        Section {
            Toggle("Notifications", isOn: $store.options.hideNotifications)
            Toggle("Desktop icons", isOn: $store.options.hideDesktopIcons)
            LabeledContent("Apps") {
                HStack(spacing: 8) {
                    Text(hiddenAppsSummary)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Button("Choose…") { showingAppPicker = true }
                        .controlSize(.small)
                        .popover(isPresented: $showingAppPicker, arrowEdge: .trailing) {
                            HiddenAppsPicker(hidden: $store.options.hiddenAppBundleIDs)
                        }
                }
            }
        } header: {
            Text("Hide while recording")
        } footer: {
            Text("Hidden apps and Velo's own controls never appear in the video. Your camera bubble does.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var hiddenAppsSummary: String {
        let ids = store.options.hiddenAppBundleIDs
        guard !ids.isEmpty else { return "None" }
        let names = ids.map(AppInfo.displayName(for:))
        return names.count <= 2 ? names.joined(separator: ", ") : "\(names[0]) + \(names.count - 1) more"
    }

    // MARK: - Devices

    @ViewBuilder
    private var devicesSection: some View {
        Section(mode == .audio ? "Audio" : "Camera & Audio") {
            if mode.capturesScreen {
                Toggle("Camera bubble", isOn: $store.options.cameraEnabled)
                if store.options.cameraEnabled {
                    devicePicker("Camera", selection: $store.options.cameraID, options: catalog.cameras)
                    autoFrameToggle
                    Toggle("Blur camera background", isOn: $store.options.cameraBackgroundBlur)
                        .help("Applies real-time person segmentation blur behind you.")
                    Toggle("Editable camera track", isOn: $store.options.separateCameraTrack)
                        .help("Records webcam separately so you can resize, split-screen, reposition, or hide it after recording.")
                    cameraEffectsRow
                }
            }
            Toggle("Microphone", isOn: $store.options.microphoneEnabled)
            if store.options.microphoneEnabled {
                devicePicker("Input device", selection: $store.options.microphoneID, options: catalog.microphones)
            }
            if mode != .camera {
                Toggle("System audio", isOn: $store.options.systemAudioEnabled)
                    .help("Sound playing on your Mac (videos, calls, apps)")
            }
        }
    }

    private var autoFrameToggle: some View {
        Toggle("Auto-frame face", isOn: $store.options.autoFrameCamera)
            .help("Keeps your face centered inside the camera bubble and turns on Center Stage / auto-focus when supported.")
    }

    @ViewBuilder
    private var cameraEffectsRow: some View {
        LabeledContent("Effects") {
            HStack(spacing: 6) {
                if catalog.activeCameraEffects.isEmpty {
                    Text("None").foregroundStyle(.secondary)
                } else {
                    Label(catalog.activeCameraEffects.joined(separator: ", "), systemImage: "bolt.fill")
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .help("These macOS camera effects run on every frame and use extra CPU and battery.")
                }
                Button("Change…", action: catalog.showCameraEffects)
                    .controlSize(.small)
            }
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            catalog.refreshCameraEffects() // the system panel has no change notification
        }
    }

    // MARK: - Quality

    @ViewBuilder
    private var qualitySection: some View {
        Section("Options") {
            if mode.capturesScreen {
                Picker("Frame rate", selection: $store.options.frameRate) {
                    ForEach(RecordingOptions.supportedFrameRates, id: \.self) { Text("\($0) fps").tag($0) }
                }
                Picker("Cursor", selection: $store.options.showsCursor) {
                    Text("System cursor").tag(true)
                    Text("Smooth cursor (added when editing)").tag(false)
                }
                .help("Smooth cursor hides the real pointer while recording; Velo then draws a gliding, resizable cursor from the recorded path.")
                Toggle("Show keystrokes HUD", isOn: $store.options.showKeystrokes)
                    .help("Displays pressed shortcuts cleanly on-screen and enables keystroke overlays in the editor.")
                Toggle("Capture UI element labels", isOn: $store.options.captureUIElements)
                    .help("Records accessibility names of clicked buttons & fields for AI agent handoff (requires Accessibility access).")
            }
            Toggle("Speaker teleprompter", isOn: $store.options.teleprompterEnabled)
                .help("Shows a floating auto-scrolling script overlay excluded from recordings.")
            if store.options.teleprompterEnabled {
                LabeledContent("Script") {
                    HStack(spacing: 8) {
                        Text(store.options.teleprompterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                             ? "Empty" : "\(store.options.teleprompterWPM) WPM")
                            .foregroundStyle(.secondary)
                        Button("Edit Script…") { showingTeleprompterEditor = true }
                            .controlSize(.small)
                    }
                }
                .sheet(isPresented: $showingTeleprompterEditor) {
                    TeleprompterScriptSheet(
                        text: $store.options.teleprompterText,
                        wpm: $store.options.teleprompterWPM
                    )
                }
            }
            if mode != .audio {
                Picker("Format", selection: $store.options.codec) {
                    ForEach(VideoCodec.allCases) { Text($0.title).tag($0) }
                }
            }
            Picker("Countdown", selection: $store.options.countdownSeconds) {
                ForEach(RecordingOptions.supportedCountdowns, id: \.self) {
                    Text($0 == 0 ? "Off" : "\($0) seconds").tag($0)
                }
            }
        }
    }

    // MARK: - Footer

    private func devicePicker(_ title: String, selection: Binding<String?>, options: [DeviceCatalog.Option<String>]) -> some View {
        Picker(title, selection: selection) {
            Text("System default").tag(String?.none)
            ForEach(options) { Text($0.name).tag(Optional($0.id)) }
        }
    }

    private var blocker: String? {
        switch mode {
        case .window where store.options.windowID == nil: "Choose a window to record"
        case .audio where !store.options.microphoneEnabled && !store.options.systemAudioEnabled:
            "Turn on the microphone or system audio"
        case .camera where catalog.cameras.isEmpty: "No camera found"
        default: nil
        }
    }

    private var startTitle: String {
        switch mode {
        case .camera: "Start Camera Recording"
        case .audio: "Start Audio Recording"
        default: "Start Recording"
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Button(action: coordinator.startRecording) {
                Label(startTitle, systemImage: mode == .audio ? "mic.circle" : "record.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!coordinator.phase.isIdle || blocker != nil)

            HStack {
                if let blocker {
                    Text(blocker).font(.caption).foregroundStyle(.orange)
                } else {
                    Button("Open Library", action: openLibrary).buttonStyle(.link)
                }
                Spacer()
                Text("⌥⇧R start / stop · ⌥⇧P pause")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding([.horizontal, .bottom], 20)
        .padding(.top, 4)
    }
}

/// Big, obvious "what do you want to record?" tiles.
private struct SourcePicker: View {
    @Binding var selection: CaptureMode

    var body: some View {
        HStack(spacing: 8) {
            ForEach(CaptureMode.allCases) { mode in
                let selected = mode == selection
                Button {
                    selection = mode
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: mode.symbolName)
                            .font(.system(size: 20, weight: .medium))
                            .frame(height: 24)
                        Text(mode.title)
                            .font(.caption.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(selected ? Color.accentColor : Color.primary.opacity(0.06))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// Lists running apps (plus previously hidden ones) with checkboxes.
private struct HiddenAppsPicker: View {
    @Binding var hidden: [String]
    @ViewState private var apps: [AppInfo] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Hide these apps").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(apps) { app in
                        Toggle(isOn: binding(for: app.id)) {
                            HStack(spacing: 8) {
                                Image(nsImage: app.icon).resizable().frame(width: 18, height: 18)
                                Text(app.name)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            }
            .frame(height: 260)
            if !hidden.isEmpty {
                Button("Show All Apps") { hidden.removeAll() }
                    .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 280)
        .onAppear { apps = AppInfo.candidates(including: hidden) }
    }

    private func binding(for bundleID: String) -> Binding<Bool> {
        Binding(
            get: { hidden.contains(bundleID) },
            set: { isOn in
                if isOn { if !hidden.contains(bundleID) { hidden.append(bundleID) } }
                else { hidden.removeAll { $0 == bundleID } }
            }
        )
    }
}

struct AppInfo: Identifiable {
    let id: String // bundle identifier
    let name: String
    let icon: NSImage

    /// Regular (Dock) apps that are running, plus hidden ones that aren't, sorted by name.
    static func candidates(including hidden: [String]) -> [AppInfo] {
        let ownID = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        var result: [AppInfo] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier, id != ownID, seen.insert(id).inserted else { continue }
            result.append(AppInfo(id: id, name: app.localizedName ?? id,
                                  icon: app.icon ?? NSWorkspace.shared.icon(for: .application)))
        }
        for id in hidden where seen.insert(id).inserted {
            result.append(AppInfo(id: id, name: displayName(for: id), icon: icon(for: id)))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func displayName(for bundleID: String) -> String {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let name = app.localizedName { return name }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID
    }

    static func icon(for bundleID: String) -> NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .application)
    }
}

private struct TeleprompterScriptSheet: View {
    @Binding var text: String
    @Binding var wpm: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Speaker Teleprompter Script")
                    .font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            TextEditor(text: $text)
                .font(.system(size: 14))
                .frame(minWidth: 420, minHeight: 220)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Text("Scroll speed")
                Slider(
                    value: Binding(get: { Double(wpm) }, set: { wpm = Int($0.rounded()) }),
                    in: 60...260,
                    step: 5
                )
                Text("\(wpm) WPM")
                    .font(.caption.monospacedDigit())
                    .frame(width: 64, alignment: .trailing)
            }
        }
        .padding(18)
    }
}
