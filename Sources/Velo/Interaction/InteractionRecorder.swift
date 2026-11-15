import AppKit
import CoreMedia
import VeloCore

/// Records clicks and the cursor path during a recording for the interaction sidecar.
///
/// Global mouse monitors don't require Accessibility permission (only keyboard
/// monitoring does), and reading `NSEvent.mouseLocation` needs no permission at
/// all, so this works out of the box.
@MainActor
final class InteractionRecorder {
    private(set) var clicks: [RawInteraction] = []
    private(set) var cursor: [RawCursorSample] = []
    private let contextTracker = AgentContextTracker()
    var contexts: [RawContextSample] { contextTracker.samples }

    private var monitors: [Any] = []
    private var timer: Timer?
    private var lastLocation: CGPoint?

    /// 60 Hz matches display refresh; the renderer resamples and smooths anyway.
    private static let sampleInterval = 1.0 / 60

    func start() {
        stop()
        clicks.removeAll()
        cursor.removeAll()
        lastLocation = nil
        contextTracker.start()

        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.recordClick(event) }
        }) {
            monitors.append(global)
        }
        // Clicks inside Velo's own windows (e.g. the camera bubble) aren't seen by the global monitor.
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.recordClick(event) }
            return event
        }) {
            monitors.append(local)
        }

        let timer = Timer(timeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleCursor() }
        }
        RunLoop.main.add(timer, forMode: .common) // keep sampling during menu tracking / drags
        self.timer = timer
        sampleCursor()
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        timer?.invalidate()
        timer = nil
        contextTracker.stop()
    }

    private var currentLocation: CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return ScreenGeometry.quartzPoint(fromCocoa: NSEvent.mouseLocation, primaryScreenHeight: primaryHeight)
    }

    private var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    private func sampleCursor() {
        let location = currentLocation
        // Only store movement; the track holds position between samples.
        guard location != lastLocation else { return }
        lastLocation = location
        cursor.append(RawCursorSample(hostTime: now, location: location))
    }

    private func recordClick(_ event: NSEvent) {
        let location = currentLocation
        let time = now
        // A sample at the exact click instant keeps the drawn cursor glued to the pulse.
        cursor.append(RawCursorSample(hostTime: time, location: location))
        lastLocation = location
        clicks.append(RawInteraction(
            hostTime: time,
            location: location,
            kind: event.type == .rightMouseDown ? .rightClick : .leftClick
        ))
        contextTracker.captureNow(at: time)
    }
}
