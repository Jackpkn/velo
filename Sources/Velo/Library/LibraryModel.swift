import AppKit
import AVFoundation
import VeloCore

/// State behind the library window: the list of recordings and file-level actions.
@MainActor
final class LibraryModel: ObservableObject {
    enum Activity: Equatable {
        case exporting(Double)
        case uploading(Double)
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
        let range = trim.isFullRange ? nil : CMTimeRange(
            start: CMTime(seconds: trim.start, preferredTimescale: 600),
            end: CMTime(seconds: trim.end, preferredTimescale: 600)
        )

        do {
            if isAudio {
                // No picture to render: a straight audio trim.
                try await MediaProcessor.trim(editor.recording.url, to: output, start: trim.start, end: trim.end)
            } else {
                try await renderVideo(editor, plan: plan, range: range, to: output)
            }
            if let transcript = try? Transcript.read(from: Transcript.sidecarURL(for: editor.recording.url)) {
                try? transcript.trimmed(start: trim.start, end: trim.end).write(to: Transcript.sidecarURL(for: output))
            }
            // Keep clicks/cursor for re-editing when the picture wasn't transformed.
            if !isAudio, plan.isIdentity, var log = editor.log {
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

    private func renderVideo(_ editor: EditorModel, plan: RenderPlan, range: CMTimeRange?, to output: URL) async throws {
        try await RenderPipeline.export(editor.recording.url, plan: plan, timeRange: range, to: output) { progress in
            Task { @MainActor in
                if case .exporting = self.activity { self.activity = .exporting(progress) }
            }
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
            try? ShareRecord(key: result.key, url: result.publicURL, sharedAt: Date()).write(for: recording.url)
            copyLink(result.publicURL)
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

    /// Deletes the uploaded copy so the link stops working.
    func stopSharing(_ recording: Recording) async {
        guard let record = shareRecord(for: recording) else { return }
        do {
            try await sharing.makeUploader().delete(key: record.key)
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
