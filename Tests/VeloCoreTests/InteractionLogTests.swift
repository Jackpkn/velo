import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import VeloCore

@Suite("InteractionLog")
struct InteractionLogTests {
    private func host(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }

    @Test func mapsAndNormalizesClicks() throws {
        var timeline = RecordingTimeline()
        timeline.start(at: host(100))
        timeline.pause(at: host(102))
        timeline.resume(at: host(105))

        let rect = CGRect(x: 100, y: 50, width: 200, height: 100)
        let raw = [
            RawInteraction(hostTime: host(101), location: CGPoint(x: 200, y: 100), kind: .leftClick),
            RawInteraction(hostTime: host(103), location: CGPoint(x: 150, y: 60), kind: .leftClick),  // paused
            RawInteraction(hostTime: host(106), location: CGPoint(x: 500, y: 60), kind: .leftClick),  // outside
            RawInteraction(hostTime: host(106), location: CGPoint(x: 300, y: 150), kind: .rightClick),
        ]

        let log = InteractionMapper.makeLog(from: raw, timeline: timeline, captureRect: rect, duration: 10)

        try #require(log.events.count == 2)
        #expect(log.events[0] == InteractionEvent(time: 1, x: 0.5, y: 0.5, kind: .leftClick))
        #expect(log.events[1] == InteractionEvent(time: 3, x: 1, y: 1, kind: .rightClick))
        #expect(log.captureWidth == 200)
    }

    @Test func trimmingRebasesEvents() {
        let log = InteractionLog(
            captureSize: CGSize(width: 10, height: 10),
            duration: 10,
            events: [
                InteractionEvent(time: 1, x: 0, y: 0, kind: .leftClick),
                InteractionEvent(time: 4, x: 0, y: 0, kind: .leftClick),
                InteractionEvent(time: 9, x: 0, y: 0, kind: .leftClick),
            ]
        )
        let trimmed = log.trimmed(start: 3, end: 6)
        #expect(trimmed.duration == 3)
        #expect(trimmed.events.map(\.time) == [1])
    }

    @Test func roundTripsThroughDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }

        let log = InteractionLog(
            captureSize: CGSize(width: 1440, height: 900),
            duration: 2,
            events: [InteractionEvent(time: 1.5, x: 0.25, y: 0.75, kind: .leftClick)]
        )
        try log.write(to: url)
        #expect(try InteractionLog.read(from: url) == log)
    }

    @Test func convertsCocoaToQuartzCoordinates() {
        let p = ScreenGeometry.quartzPoint(fromCocoa: CGPoint(x: 10, y: 900), primaryScreenHeight: 1000)
        #expect(p == CGPoint(x: 10, y: 100))

        let r = ScreenGeometry.quartzRect(fromCocoa: CGRect(x: 0, y: 0, width: 100, height: 200), primaryScreenHeight: 1000)
        #expect(r == CGRect(x: 0, y: 800, width: 100, height: 200))
    }
}
