import AppKit
import AVFoundation
import VeloCore

/// State behind the library window: the list of recordings and file-level actions.
@MainActor
final class LibraryModel: ObservableObject {
    enum Activity: Equatable {
        case exporting(Double)
        case uploading(Double)
        case stitching
    }

    @Published private(set) var recordings: [Recording] = []
    @Published var selection: Recording.ID?
    @Published private(set) var activity: Activity?
    @Published var errorMessage: String?
    @Published var notice: String?

    let library: RecordingLibrary
    let sharing: SharingSettings
    private var thumbnails: [URL: NSImage] = [:]
    private var currentJob: Task<Void, Never>?

    init(library: RecordingLibrary, sharing: SharingSettings) {
        self.library = library
        self.sharing = sharing
    }

    var selectedRecording: Recording? {
        recordings.first { $0.id == selection }
    }

    var isBusy: Bool { activity != nil }

    func reload(selecting url: URL? = nil) {
        do {
            recordings = try library.recordings()
        } catch {
            recordings = []
            errorMessage = error.localizedDescription
        }
        if let url {
            selection = url
        } else if selectedRecording == nil {
            selection = recordings.first?.id
        }
    }

    func thumbnail(for recording: Recording) async -> NSImage? {
        guard !recording.isAudioOnly else { return nil }
        if let cached = thumbnails[recording.url] { return cached }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: recording.url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 320)
        guard let (cgImage, _) = try? await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)) else {
            return nil
        }
        let image = NSImage(cgImage: cgImage, size: .zero)
        thumbnails[recording.url] = image
        return image
    }

    // MARK: - File actions

    /// Puts the file on the pasteboard so it can be pasted into Slack, Mail, Finder…
    func copyToPasteboard(_ recording: Recording) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([recording.url as NSURL])
    }

    /// Exports pending edits first when needed, then copies the resulting file to the pasteboard.
    @discardableResult
    func copyVideo(_ editor: EditorModel) async -> Bool {
        guard editor.hasEdits else {
            copyToPasteboard(editor.recording)
            return true
        }
        guard !isBusy, let exported = await exportEdited(editor) else { return false }
        copyToPasteboard(exported)
        notice = "Edited video exported & copied to clipboard"
        return true
    }

    func hasSavedEdits(for recording: Recording) -> Bool {
        FileManager.default.fileExists(atPath: EditSettings.sidecarURL(for: recording.url).path)
    }

    func revealInFinder(_ recording: Recording) {
        NSWorkspace.shared.activateFileViewerSelecting([recording.url])
    }

    func delete(_ recording: Recording) {
        do {
            try library.trash(recording)
            for sidecar in [EditSettings.sidecarURL(for: recording.url),
                            ShareRecord.sidecarURL(for: recording.url),
                            Transcript.sidecarURL(for: recording.url)]
            where FileManager.default.fileExists(atPath: sidecar.path) {
                try? FileManager.default.trashItem(at: sidecar, resultingItemURL: nil)
            }
            let keyframesDir = KeyframeExtractor.keyframesDirectory(for: recording.url, library: library)
            if FileManager.default.fileExists(atPath: keyframesDir.path) {
                try? FileManager.default.removeItem(at: keyframesDir)
            }
            thumbnails[recording.url] = nil
            if selection == recording.id { selection = nil }
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func cancelCurrentJob() {
        currentJob?.cancel()
    }

    // MARK: - Export

    /// Renders the editor's edits into a new recording, leaving the original untouched.
    @discardableResult
    func exportEdited(_ editor: EditorModel) async -> Recording? {
        guard !isBusy else { return nil }
        activity = .exporting(0)
        defer { activity = nil }

        let trim = editor.trim
        let plan = editor.makePlan()
        let isAudio = editor.recording.isAudioOnly
        let output = library.newRecordingURL(suffix: "(edited)", pathExtension: isAudio ? "m4a" : "mp4")

        do {
            if isAudio {
                let timelineChanged = !editor.timelinePlan.isIdentity(forSourceDuration: editor.duration)
                if !timelineChanged && !editor.settings.audio.isActive {
                    try await MediaProcessor.trim(editor.recording.url, to: output, start: trim.start, end: trim.end)
                } else {
                    let temp = library.newCaptureURL(pathExtension: "m4a")
                    try await MediaProcessor.trim(editor.recording.url, to: temp, start: trim.start, end: trim.end)
                    if editor.settings.audio.isActive {
                        try await AudioEnhancer.processVideoPreservingTrack(input: temp, style: editor.settings.audio, to: output)
                        try? FileManager.default.removeItem(at: temp)
                    } else {
                        try FileManager.default.moveItem(at: temp, to: output)
                    }
                }
            } else {
                try await renderVideo(editor, plan: plan, to: output)
            }
            if let transcript = try? Transcript.read(from: Transcript.sidecarURL(for: editor.recording.url)) {
                try? transcript.trimmed(start: trim.start, end: trim.end).write(to: Transcript.sidecarURL(for: output))
            }
            // Keep clicks/cursor for re-editing when the picture/timeline wasn't transformed.
            if !isAudio, plan.isIdentity, editor.timelinePlan.isIdentity(forSourceDuration: editor.duration), var log = editor.log {
                log = log.trimmed(start: trim.start, end: trim.end)
                try? log.write(to: RecordingLibrary.sidecarURL(for: output))
            }
            reload(selecting: output)
            return selectedRecording
        } catch {
            try? FileManager.default.removeItem(at: output)
            errorMessage = "Couldn't export: \(error.localizedDescription)"
            return nil
        }
    }

    private func renderVideo(_ editor: EditorModel, plan: RenderPlan, to output: URL) async throws {
        try await RenderPipeline.exportEdited(editor.recording.url, settings: editor.settings, plan: plan, to: output) { progress in
            Task { @MainActor in
                if case .exporting = self.activity { self.activity = .exporting(progress) }
            }
        }
    }

    /// Exports an edited video clip as a lightweight looping animated GIF and reveals it in Finder.
    func exportGIF(_ editor: EditorModel) async -> URL? {
        guard !isBusy, !editor.recording.isAudioOnly else { return nil }
        activity = .exporting(0)
        defer { activity = nil }

        let destination = library.newRecordingURL(pathExtension: "gif")
        let transcript = try? Transcript.read(from: Transcript.sidecarURL(for: editor.recording.url))
        do {
            try await GIFExporter.export(
                videoURL: editor.recording.url,
                settings: editor.settings,
                log: editor.log,
                transcript: transcript,
                to: destination
            ) { progress in
                Task { @MainActor in
                    if case .exporting = self.activity { self.activity = .exporting(progress) }
                }
            }
            NSWorkspace.shared.activateFileViewerSelecting([destination])
            notice = "Animated GIF exported (\(destination.lastPathComponent))"
            return destination
        } catch {
            try? FileManager.default.removeItem(at: destination)
            errorMessage = "Couldn't export GIF: \(error.localizedDescription)"
            return nil
        }
    }

    /// Extracts keyframes (when video) + transcript + clicks + URLs and copies an Agent Prompt.
    func copyAgentPrompt(_ editor: EditorModel, goal: String? = nil) async {
        let recording = editor.recording
        let transcript = try? Transcript.read(from: Transcript.sidecarURL(for: recording.url))
        var keyframes: [AgentKeyframe] = []
        if !recording.isAudioOnly {
            let dir = KeyframeExtractor.keyframesDirectory(for: recording.url, library: library)
            keyframes = (try? await KeyframeExtractor.extract(
                from: recording.url,
                log: editor.log,
                to: dir
            )) ?? []
        }
        let prompt = AgentPromptBuilder.build(
            recording: recording,
            duration: editor.duration,
            log: editor.log,
            transcript: transcript,
            keyframes: keyframes,
            options: AgentPromptOptions(userGoal: goal)
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
        notice = keyframes.isEmpty ? "Agent prompt copied" : "Agent prompt + \(keyframes.count) screenshots copied"
    }

    /// Concatenates two or more clips from the library into a new recording.
    @discardableResult
    func stitch(_ recordings: [Recording]) async -> Recording? {
        guard !isBusy, recordings.count >= 2 else { return nil }
        activity = .stitching
        defer { activity = nil }

        let allAudio = recordings.allSatisfy(\.isAudioOnly)
        let output = library.newRecordingURL(suffix: "(stitched)", pathExtension: allAudio ? "m4a" : "mp4")
        let inputs = recordings.map(\.url)
        do {
            let durations = try await MediaProcessor.stitch(inputs, to: output)
            MediaProcessor.stitchSidecars(for: inputs, durations: durations, to: output)
            reload(selecting: output)
            notice = "Combined \(recordings.count) clips"
            return selectedRecording
        } catch {
            try? FileManager.default.removeItem(at: output)
            errorMessage = "Couldn't combine clips: \(error.localizedDescription)"
            return nil
        }
    }

    // MARK: - Sharing

    func shareRecord(for recording: Recording) -> ShareRecord? {
        ShareRecord.read(for: recording.url)
    }

    /// Uploads (exporting edits first if needed) and copies the public link.
    func share(_ editor: EditorModel) {
        guard !isBusy else { return }
        guard sharing.isConfigured else {
            NotificationCenter.default.post(name: .veloOpenSharingSettings, object: nil)
            return
        }
        currentJob = Task {
            var recording = editor.recording
            if editor.hasEdits {
                guard let exported = await exportEdited(editor) else { return }
                recording = exported
            }
            await upload(recording)
        }
    }

    private func upload(_ recording: Recording) async {
        activity = .uploading(0)
        defer { activity = nil }
        do {
            let uploader = try sharing.makeUploader()
            let result = try await uploader.upload(fileAt: recording.url, recordedAt: recording.createdAt) { progress in
                Task { @MainActor in
                    if case .uploading = self.activity { self.activity = .uploading(progress.fractionCompleted) }
                }
            }

            var shareURL = result.publicURL
            var pageKey: String?
            if sharing.uploadSharePage {
                let transcript = try? Transcript.read(from: Transcript.sidecarURL(for: recording.url))
                let editSettings = try? EditSettings.read(from: EditSettings.sidecarURL(for: recording.url))
                let log = try? InteractionLog.read(from: recording.sidecarURL)
                let chapters = editSettings?.chapters ?? log?.chapters ?? []
                let asset = AVURLAsset(url: recording.url)
                let durationTime = try? await asset.load(.duration)
                let duration = (durationTime?.isNumeric == true) ? (durationTime?.seconds ?? 0) : 0
                let html = SharePageBuilder.html(for: SharePageContext(
                    title: recording.title,
                    mediaURL: result.publicURL,
                    isAudioOnly: recording.isAudioOnly,
                    duration: duration,
                    recordedAt: recording.createdAt,
                    transcript: transcript,
                    chapters: chapters
                ))
                let tempHTML = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension("html")
                defer { try? FileManager.default.removeItem(at: tempHTML) }
                try html.write(to: tempHTML, atomically: true, encoding: .utf8)
                let candidatePageKey = SharePageBuilder.htmlKey(forMediaKey: result.key)
                let pageResult = try await uploader.upload(
                    fileAt: tempHTML,
                    key: candidatePageKey,
                    contentType: "text/html; charset=utf-8"
                )
                pageKey = pageResult.key
                shareURL = pageResult.publicURL
            }

            try? ShareRecord(key: result.key, pageKey: pageKey, url: shareURL, sharedAt: Date()).write(for: recording.url)
            copyLink(shareURL)
            objectWillChange.send()
        } catch UploadError.cancelled {
            // User cancelled; nothing to report.
        } catch {
            let suggestion = (error as? UploadError)?.recoverySuggestion.map { "\n\n\($0)" } ?? ""
            errorMessage = "Upload failed: \(error.localizedDescription)\(suggestion)"
        }
    }

    func copyLink(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        notice = "Link copied to clipboard"
    }

    /// Deletes the uploaded copy (and HTML share page if uploaded) so the link stops working.
    func stopSharing(_ recording: Recording) async {
        guard let record = shareRecord(for: recording) else { return }
        do {
            let uploader = try sharing.makeUploader()
            try await uploader.delete(key: record.key)
            if let pageKey = record.pageKey {
                try? await uploader.delete(key: pageKey)
            }
            ShareRecord.remove(for: recording.url)
            notice = "Link disabled"
            objectWillChange.send()
        } catch {
            errorMessage = "Couldn't remove the shared copy: \(error.localizedDescription)"
        }
    }
}

extension Notification.Name {
    static let veloOpenSharingSettings = Notification.Name("app.velo.openSharingSettings")
}
