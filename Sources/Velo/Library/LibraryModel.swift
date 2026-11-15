import AppKit
import AVFoundation
import VeloCore

/// State behind the library window: the list of recordings and file actions.
@MainActor
final class LibraryModel: ObservableObject {
    @Published private(set) var recordings: [Recording] = []
    @Published var selection: Recording.ID?
    @Published private(set) var isExporting = false
    @Published var errorMessage: String?

    let library: RecordingLibrary
    private var thumbnails: [URL: NSImage] = [:]

    init(library: RecordingLibrary) {
        self.library = library
    }

    var selectedRecording: Recording? {
        recordings.first { $0.id == selection }
    }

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

    // MARK: - Actions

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
            thumbnails[recording.url] = nil
            if selection == recording.id { selection = nil }
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Saves an edited copy (trimmed and/or auto-zoomed), leaving the original untouched.
    func exportCopy(of recording: Recording, range: TrimRange, zoom: ZoomSettings?) async {
        let trims = range.canTrim
        guard trims || zoom != nil, !isExporting else { return }
        isExporting = true
        defer { isExporting = false }

        let suffix = [trims ? "trimmed" : nil, zoom != nil ? "zoomed" : nil].compactMap { $0 }.joined(separator: ", ")
        let output = library.newRecordingURL(suffix: "(\(suffix))")
        let sourceLog = try? InteractionLog.read(from: recording.sidecarURL)
        var intermediate: URL?
        defer { intermediate.map { try? FileManager.default.removeItem(at: $0) } }

        do {
            var source = recording.url
            var log = sourceLog
            if trims {
                let trimmedURL = zoom == nil ? output : library.newCaptureURL(pathExtension: "mp4")
                try await MediaProcessor.trim(recording.url, to: trimmedURL, start: range.start, end: range.end)
                if zoom != nil { intermediate = trimmedURL }
                source = trimmedURL
                log = log?.trimmed(start: range.start, end: range.end)
            }
            if let zoom {
                guard let log else { throw RenderPipeline.RenderError.cannotExport }
                var plan = RenderPlan(); plan.zoom = ZoomTimeline(log: log, settings: zoom); try await RenderPipeline.export(source, plan: plan, to: output)
            }
            // A zoomed video's clicks no longer line up with the frame, so only plain trims keep a sidecar.
            if zoom == nil, let log {
                try? log.write(to: RecordingLibrary.sidecarURL(for: output))
            }
            reload(selecting: output)
        } catch {
            try? FileManager.default.removeItem(at: output)
            errorMessage = "Couldn't export the video: \(error.localizedDescription)"
        }
    }
}
