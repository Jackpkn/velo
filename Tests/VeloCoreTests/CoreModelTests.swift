import Foundation
import Testing
@testable import VeloCore

@Suite("TrimRange & formatting")
struct TrimRangeTests {
    @Test func startsAsFullRange() {
        let range = TrimRange(duration: 10)
        #expect(range.isFullRange)
        #expect(!range.canTrim)
        #expect(range.length == 10)
    }

    @Test func clampsHandles() {
        var range = TrimRange(duration: 10)
        range.setStart(-5)
        #expect(range.start == 0)
        range.setEnd(50)
        #expect(range.end == 10)

        range.setEnd(3)
        range.setStart(9) // cannot cross end; keeps minimum length
        #expect(range.start == 3 - TrimRange.minimumLength)
        #expect(range.canTrim)
    }

    @Test func endCannotCrossStart() {
        var range = TrimRange(duration: 10)
        range.setStart(6)
        range.setEnd(1)
        #expect(range.end == 6 + TrimRange.minimumLength)
    }

    @Test func formatsDurations() {
        #expect(DurationFormatter.string(seconds: 0) == "0:00")
        #expect(DurationFormatter.string(seconds: 5.9) == "0:05")
        #expect(DurationFormatter.string(seconds: 754) == "12:34")
        #expect(DurationFormatter.string(seconds: 3723) == "1:02:03")
        #expect(DurationFormatter.string(seconds: .nan) == "0:00")
    }
}

@Suite("RecordingOptions")
struct RecordingOptionsTests {
    @Test func decodesWithMissingKeys() throws {
        let json = #"{"frameRate": 60, "codec": "hevc"}"#.data(using: .utf8)!
        let options = try JSONDecoder().decode(RecordingOptions.self, from: json)
        #expect(options.frameRate == 60)
        #expect(options.codec == .hevc)
        #expect(options.cameraEnabled)
        #expect(options.autoFrameCamera)
        #expect(options.mode == .display)
    }

    @Test func persistsAutoFrameCameraSetting() throws {
        var options = RecordingOptions()
        #expect(options.autoFrameCamera)
        options.autoFrameCamera = false
        let data = try JSONEncoder().encode(options)
        let decoded = try JSONDecoder().decode(RecordingOptions.self, from: data)
        #expect(!decoded.autoFrameCamera)
    }

    @Test func sanitizesUnsupportedValues() throws {
        let json = #"{"frameRate": 144, "countdownSeconds": 99}"#.data(using: .utf8)!
        let options = try JSONDecoder().decode(RecordingOptions.self, from: json)
        #expect(options.frameRate == 30)
        #expect(options.countdownSeconds == 10)
    }

    @Test func bitRateIsClamped() {
        #expect(VideoEncodingProfile.averageBitRate(width: 10, height: 10, frameRate: 30, codec: .h264) == VideoEncodingProfile.minimumBitRate)
        #expect(VideoEncodingProfile.averageBitRate(width: 8000, height: 8000, frameRate: 60, codec: .h264) == VideoEncodingProfile.maximumBitRate)
        #expect(VideoEncodingProfile.averageBitRate(width: 1920, height: 1080, frameRate: 30, codec: .h264) == 6_220_800)
    }

    @Test func evenPixels() {
        #expect(VideoEncodingProfile.evenPixels(1081) == 1080)
        #expect(VideoEncodingProfile.evenPixels(1080.6) == 1080)
        #expect(VideoEncodingProfile.evenPixels(0.2) == 2)
    }
}

@Suite("RecordingLibrary")
struct RecordingLibraryTests {
    private func makeLibrary() throws -> (RecordingLibrary, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("velo-tests-\(UUID().uuidString)")
        let library = RecordingLibrary(directory: dir)
        try library.prepare()
        return (library, dir)
    }

    @Test func namesAreDeterministic() {
        let date = Date(timeIntervalSince1970: 0)
        #expect(RecordingNaming.baseName(for: date, timeZone: TimeZone(identifier: "UTC")!) == "Velo 1970-01-01 at 00.00.00")
    }

    @Test func uniqueURLAvoidsCollisions() {
        let dir = URL(fileURLWithPath: "/tmp/x")
        let taken: Set<String> = ["/tmp/x/A.mp4", "/tmp/x/A 2.mp4"]
        let url = RecordingNaming.uniqueURL(in: dir, baseName: "A", pathExtension: "mp4") { taken.contains($0.path) }
        #expect(url.lastPathComponent == "A 3.mp4")
    }

    @Test func listsOnlyVideosAndSkipsCaptureDir() throws {
        let (library, dir) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: dir) }

        let video = dir.appendingPathComponent("Velo one.mp4")
        try Data([0]).write(to: video)
        try Data([0]).write(to: RecordingLibrary.sidecarURL(for: video))
        try Data([0]).write(to: library.newCaptureURL())

        let recordings = try library.recordings()
        #expect(recordings.map(\.title) == ["Velo one"])
        #expect(recordings[0].sidecarURL.lastPathComponent == "Velo one.velo.json")
    }

    @Test func removesStaleCaptures() throws {
        let (library, dir) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: dir) }

        try Data([0]).write(to: library.newCaptureURL())
        library.removeStaleCaptures()
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: library.captureDirectory.path)
        #expect(leftovers.isEmpty)
    }
}
