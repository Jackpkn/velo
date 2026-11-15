import SwiftUI
import VeloCore

/// The "New Recording" window: pick source, camera, audio and quality.
struct RecorderView: View {
    @ObservedObject var store: OptionsStore
    @ObservedObject var catalog: DeviceCatalog
    @ObservedObject var coordinator: RecordingCoordinator
    let openLibrary: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Record") {
                    Picker("Source", selection: $store.options.mode) {
                        ForEach(CaptureMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    sourceDetail
                }

                Section("Camera & Audio") {
                    Toggle("Camera bubble", isOn: $store.options.cameraEnabled)
                    if store.options.cameraEnabled {
                        devicePicker("Camera", selection: $store.options.cameraID, options: catalog.cameras)
                        cameraEffectsRow
                    }
                    Toggle("Microphone", isOn: $store.options.microphoneEnabled)
                    if store.options.microphoneEnabled {
                        devicePicker("Microphone", selection: $store.options.microphoneID, options: catalog.microphones)
                    }
                    Toggle("System audio", isOn: $store.options.systemAudioEnabled)
                }

                Section("Quality") {
                    Picker("Frame rate", selection: $store.options.frameRate) {
                        ForEach(RecordingOptions.supportedFrameRates, id: \.self) { Text("\($0) fps").tag($0) }
                    }
                    Picker("Format", selection: $store.options.codec) {
                        ForEach(VideoCodec.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Countdown", selection: $store.options.countdownSeconds) {
                        ForEach(RecordingOptions.supportedCountdowns, id: \.self) {
                            Text($0 == 0 ? "Off" : "\($0) seconds").tag($0)
                        }
                    }
                    Picker("Cursor", selection: $store.options.showsCursor) {
                        Text("System cursor").tag(true)
                        Text("Smooth cursor (added when editing)").tag(false)
                    }
                    .help("Smooth cursor hides the real pointer while recording; Velo then draws a gliding, resizable cursor from the recorded path.")
                }
            }
            .formStyle(.grouped)

            footer
        }
        .frame(width: 400)
        .onChange(of: store.options.cameraEnabled) { coordinator.refreshCamera() }
        .onChange(of: store.options.cameraID) { coordinator.refreshCamera() }
        .task(id: store.options.mode) {
            if store.options.mode == .window { await catalog.refreshWindows() }
        }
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

    @ViewBuilder
    private var sourceDetail: some View {
        switch store.options.mode {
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
        case .area:
            Text("After you press Record, drag to select the area to capture.")
                .foregroundStyle(.secondary)
        }
    }

    private func devicePicker(_ title: String, selection: Binding<String?>, options: [DeviceCatalog.Option<String>]) -> some View {
        Picker(title, selection: selection) {
            Text("System default").tag(String?.none)
            ForEach(options) { Text($0.name).tag(Optional($0.id)) }
        }
    }

    private var canStart: Bool {
        coordinator.phase.isIdle && !(store.options.mode == .window && store.options.windowID == nil)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Button(action: coordinator.startRecording) {
                Label("Start Recording", systemImage: "record.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!canStart)

            HStack {
                Button("Open Library", action: openLibrary)
                    .buttonStyle(.link)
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
