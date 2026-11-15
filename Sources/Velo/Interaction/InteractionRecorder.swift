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
    private(set) var chapters: [RawChapterMarker] = []
    private(set) var cutMarkers: [CMTimeRange] = []
    private let contextTracker = AgentContextTracker()
    private let keystrokeMonitor = KeystrokeMonitor()
    var contexts: [RawContextSample] { contextTracker.samples }
    var keystrokes: [RawKeystrokeSample] { keystrokeMonitor.samples }

    var captureUIElements = true
    var recordKeystrokes = true
    var onKeystroke: ((_ label: String, _ isShortcut: Bool) -> Void)?

    private var monitors: [Any] = []
    private var timer: Timer?
    private var lastLocation: CGPoint?

    /// 60 Hz matches display refresh; the renderer resamples and smooths anyway.
    private static let sampleInterval = 1.0 / 60

    func start() {
        stop()
        clicks.removeAll()
        cursor.removeAll()
        chapters.removeAll()
        cutMarkers.removeAll()
        lastLocation = nil
        contextTracker.start()
        if recordKeystrokes {
            keystrokeMonitor.onKeystroke = { [weak self] label, isShortcut in
                self?.onKeystroke?(label, isShortcut)
            }
            keystrokeMonitor.start()
        }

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
        keystrokeMonitor.stop()
        contextTracker.stop()
    }

    func markChapter(title: String? = nil) {
        let label = (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? "Chapter \(chapters.count + 1)"
        chapters.append(RawChapterMarker(hostTime: now, title: label))
    }

    func markCutLastSeconds(_ seconds: Double = 10.0) {
        let end = now
        let start = CMTimeSubtract(end, CMTime(seconds: seconds, preferredTimescale: 600))
        cutMarkers.append(CMTimeRange(start: start, end: end))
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
        let element = captureUIElements ? AccessibilityElementInspector.inspectElement(at: location) : nil
        clicks.append(RawInteraction(
            hostTime: time,
            location: location,
            kind: event.type == .rightMouseDown ? .rightClick : .leftClick,
            targetElement: element
        ))
        contextTracker.captureNow(at: time)
    }
}
