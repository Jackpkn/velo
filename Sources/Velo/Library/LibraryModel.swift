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

    /// Saves the selected range as a new recording, leaving the original untouched.
    func saveTrimmedCopy(of recording: Recording, range: TrimRange) async {
        guard range.canTrim, !isExporting else { return }
        isExporting = true
        defer { isExporting = false }

        let output = library.newRecordingURL(suffix: "(trimmed)")
        do {
            try await MediaProcessor.trim(recording.url, to: output, start: range.start, end: range.end)
            if let log = try? InteractionLog.read(from: recording.sidecarURL) {
                try? log.trimmed(start: range.start, end: range.end).write(to: RecordingLibrary.sidecarURL(for: output))
            }
            reload(selecting: output)
        } catch {
            try? FileManager.default.removeItem(at: output)
            errorMessage = "Couldn't trim the video: \(error.localizedDescription)"
        }
    }
}
