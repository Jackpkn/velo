import CoreMedia
import Testing
@testable import VeloCore

private func t(_ seconds: Double) -> CMTime {
    CMTime(seconds: seconds, preferredTimescale: 600)
}

@Suite("RecordingTimeline")
struct RecordingTimelineTests {
    @Test func dropsSamplesBeforeStart() {
        var timeline = RecordingTimeline()
        #expect(timeline.outputTime(for: t(5)) == nil)
        timeline.start(at: t(10))
        #expect(timeline.outputTime(for: t(9.9)) == nil)
        #expect(timeline.outputTime(for: t(10)) == .zero)
        #expect(timeline.outputTime(for: t(12.5))?.seconds == 2.5)
    }

    @Test func startIsIdempotent() {
        var timeline = RecordingTimeline()
        timeline.start(at: t(10))
        timeline.start(at: t(20))
        #expect(timeline.origin == t(10))
    }

    @Test func removesPausedSpans() {
        var timeline = RecordingTimeline()
        timeline.start(at: t(0))
        timeline.pause(at: t(4))
        #expect(timeline.isPaused)
        #expect(timeline.outputTime(for: t(5)) == nil)
        timeline.resume(at: t(10))
        #expect(!timeline.isPaused)

        // A late sample stamped inside the pause window is still dropped.
        #expect(timeline.outputTime(for: t(7)) == nil)
        #expect(timeline.outputTime(for: t(3))?.seconds == 3)
        #expect(timeline.outputTime(for: t(10))?.seconds == 4)
        #expect(timeline.outputTime(for: t(12))?.seconds == 6)
    }

    @Test func handlesMultiplePauses() {
        var timeline = RecordingTimeline()
        timeline.start(at: t(0))
        timeline.pause(at: t(2)); timeline.resume(at: t(5))   // -3
        timeline.pause(at: t(8)); timeline.resume(at: t(9))   // -1
        #expect(timeline.outputTime(for: t(10))?.seconds == 6)
        #expect(timeline.pauses.count == 2)
    }

    @Test func elapsedFreezesWhilePaused() {
        var timeline = RecordingTimeline()
        timeline.start(at: t(0))
        timeline.pause(at: t(3))
        #expect(timeline.elapsed(at: t(100)).seconds == 3)
        timeline.resume(at: t(10))
        #expect(timeline.elapsed(at: t(12)).seconds == 5)
    }

    @Test func pauseBeforeStartIsIgnored() {
        var timeline = RecordingTimeline()
        timeline.pause(at: t(1))
        #expect(!timeline.isPaused)
    }
}
