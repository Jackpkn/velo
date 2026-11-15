import Foundation

/// A finished recording on disk.
public struct Recording: Identifiable, Hashable {
    public var url: URL
    public var createdAt: Date
    public var fileSize: Int64

    public var id: URL { url }
    public var title: String { url.deletingPathExtension().lastPathComponent }
    public var sidecarURL: URL { RecordingLibrary.sidecarURL(for: url) }
    /// Audio-only recordings (`.m4a`) have no picture to edit.
    public var isAudioOnly: Bool { RecordingLibrary.audioExtensions.contains(url.pathExtension.lowercased()) }

    public init(url: URL, createdAt: Date, fileSize: Int64) {
        self.url = url
        self.createdAt = createdAt
        self.fileSize = fileSize
    }
}

public enum RecordingNaming {
    public static let prefix = "Velo"

    /// e.g. "Velo 2026-11-15 at 12.03.44" — sorts chronologically and is Finder-safe.
    public static func baseName(for date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "\(prefix) \(formatter.string(from: date))"
    }

    /// Returns `<base>.<ext>`, or `<base> 2.<ext>`, `<base> 3.<ext>`… if taken.
    public static func uniqueURL(
        in directory: URL,
        baseName: String,
        pathExtension: String,
        exists: (URL) -> Bool
    ) -> URL {
        var candidate = directory.appendingPathComponent(baseName).appendingPathExtension(pathExtension)
        var counter = 2
        while exists(candidate) {
            candidate = directory
                .appendingPathComponent("\(baseName) \(counter)")
                .appendingPathExtension(pathExtension)
            counter += 1
        }
        return candidate
    }
}

/// Owns the on-disk layout of recordings:
///
///     ~/Movies/Velo/
///       Velo 2026-11-15 at 12.03.44.mp4
///       Velo 2026-11-15 at 12.03.44.velo.json   ← interaction sidecar
///       .capture/                                ← in-flight raw captures
public struct RecordingLibrary {
    public static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]
    public static let audioExtensions: Set<String> = ["m4a"]
    public static let mediaExtensions: Set<String> = videoExtensions.union(audioExtensions)
    public static let sidecarSuffix = ".velo.json"
    public static let cameraSuffix = ".cam.mp4"

    public let directory: URL
    private let fileManager: FileManager

    public init(directory: URL = RecordingLibrary.defaultDirectory, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Velo", isDirectory: true)
    }

    public var captureDirectory: URL {
        directory.appendingPathComponent(".capture", isDirectory: true)
    }

    public static func sidecarURL(for videoURL: URL) -> URL {
        let base = videoURL.deletingPathExtension().lastPathComponent
        return videoURL.deletingLastPathComponent().appendingPathComponent(base + sidecarSuffix)
    }

    public static func cameraURL(for videoURL: URL) -> URL {
        let base = videoURL.deletingPathExtension().lastPathComponent
        return videoURL.deletingLastPathComponent().appendingPathComponent(base + cameraSuffix)
    }

    public func prepare() throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: captureDirectory, withIntermediateDirectories: true)
    }

    public func newRecordingURL(date: Date = Date(), suffix: String? = nil, pathExtension: String = "mp4") -> URL {
        var base = RecordingNaming.baseName(for: date)
        if let suffix { base += " \(suffix)" }
        return RecordingNaming.uniqueURL(in: directory, baseName: base, pathExtension: pathExtension) {
            fileManager.fileExists(atPath: $0.path)
        }
    }

    /// Scratch file for in-flight work; cleaned up on next launch if left behind.
    public func newCaptureURL(pathExtension: String = "mov") -> URL {
        captureDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(pathExtension)
    }

    /// All recordings, newest first.
    public func recordings() throws -> [Recording] {
        guard fileManager.fileExists(atPath: directory.path) else { return [] }
        let keys: [URLResourceKey] = [.creationDateKey, .fileSizeKey, .isRegularFileKey]
        let urls = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )
        return urls
            .filter {
                Self.mediaExtensions.contains($0.pathExtension.lowercased())
                    && !$0.lastPathComponent.hasSuffix(Self.cameraSuffix)
            }
            .compactMap { url -> Recording? in
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true
                else { return nil }
                return Recording(
                    url: url,
                    createdAt: values.creationDate ?? .distantPast,
                    fileSize: Int64(values.fileSize ?? 0)
                )
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Moves a recording and its sidecar(s) to the Trash (recoverable by the user).
    public func trash(_ recording: Recording) throws {
        try fileManager.trashItem(at: recording.url, resultingItemURL: nil)
        let extras = [
            recording.sidecarURL,
            EditSettings.sidecarURL(for: recording.url),
            Transcript.sidecarURL(for: recording.url),
            Self.cameraURL(for: recording.url),
        ]
        for extra in extras where fileManager.fileExists(atPath: extra.path) {
            try? fileManager.trashItem(at: extra, resultingItemURL: nil)
        }
    }

    /// Removes raw captures left behind by a crash or force-quit.
    public func removeStaleCaptures() {
        guard let leftovers = try? fileManager.contentsOfDirectory(at: captureDirectory, includingPropertiesForKeys: nil) else { return }
        for url in leftovers {
            try? fileManager.removeItem(at: url)
        }
    }
}
