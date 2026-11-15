import AppKit
import CoreMedia
import VeloCore

/// Records mouse clicks during a recording for the interaction sidecar.
///
/// Global mouse monitors don't require Accessibility permission (only keyboard
/// monitoring does), so this works out of the box.
@MainActor
final class ClickMonitor {
    private(set) var events: [RawInteraction] = []
    private var monitors: [Any] = []

    func start() {
        stop()
        events.removeAll()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]

        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.record(event) }
        }) {
            monitors.append(global)
        }
        // Clicks inside Velo's own windows (e.g. the camera bubble) aren't seen by the global monitor.
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.record(event) }
            return event
        }) {
            monitors.append(local)
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func record(_ event: NSEvent) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let location = ScreenGeometry.quartzPoint(fromCocoa: NSEvent.mouseLocation, primaryScreenHeight: primaryHeight)
        events.append(RawInteraction(
            hostTime: CMClockGetTime(CMClockGetHostTimeClock()),
            location: location,
            kind: event.type == .rightMouseDown ? .rightClick : .leftClick
        ))
    }
}
