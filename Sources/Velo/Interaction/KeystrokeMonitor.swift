import AppKit
import CoreMedia
import VeloCore

/// Captures local and best-effort global keyboard shortcuts / key presses during
/// recording and formats crisp macOS keycap labels (e.g. `⌘C`, `⌥⇧P`, `⏎`).
@MainActor
final class KeystrokeMonitor {
    private(set) var samples: [RawKeystrokeSample] = []
    private var monitors: [Any] = []

    var onKeystroke: ((_ label: String, _ isShortcut: Bool) -> Void)?

    func start() {
        stop()
        samples.removeAll()

        let mask: NSEvent.EventTypeMask = [.keyDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }) {
            monitors.append(local)
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func handle(_ event: NSEvent) {
        if event.isARepeat { return }
        guard let formatted = Self.format(event) else { return }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        let duration = formatted.isShortcut ? 1.35 : 0.9
        samples.append(RawKeystrokeSample(
            hostTime: now,
            label: formatted.label,
            isShortcut: formatted.isShortcut,
            duration: duration
        ))
        onKeystroke?(formatted.label, formatted.isShortcut)
    }

    static func format(_ event: NSEvent) -> (label: String, isShortcut: Bool)? {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let hasPrimaryModifier = !flags.intersection([.command, .option, .control]).isEmpty

        let keyText: String
        let isSpecialKey: Bool
        switch event.keyCode {
        case 36, 76: keyText = "⏎"; isSpecialKey = true
        case 48: keyText = "⇥"; isSpecialKey = true
        case 49: keyText = hasPrimaryModifier ? "Space" : "␣"; isSpecialKey = hasPrimaryModifier
        case 51: keyText = "⌫"; isSpecialKey = true
        case 53: keyText = "⎋"; isSpecialKey = true
        case 123: keyText = "←"; isSpecialKey = true
        case 124: keyText = "→"; isSpecialKey = true
        case 125: keyText = "↓"; isSpecialKey = true
        case 126: keyText = "↑"; isSpecialKey = true
        default:
            let raw = event.charactersIgnoringModifiers?.trimmingCharacters(in: .controlCharacters) ?? ""
            guard !raw.isEmpty else { return nil }
            keyText = raw.count == 1 ? raw.uppercased() : raw
            isSpecialKey = false
        }

        // Skip plain unmodified single-letter typing clutter unless it's a shortcut or special key;
        // keeps HUD & logs focused on meaningful actions (still allows single keys if modifier/special).
        guard hasPrimaryModifier || isSpecialKey else { return nil }

        var prefix = ""
        if flags.contains(.control) { prefix += "⌃" }
        if flags.contains(.option) { prefix += "⌥" }
        if flags.contains(.shift) { prefix += "⇧" }
        if flags.contains(.command) { prefix += "⌘" }

        return (prefix + keyText, hasPrimaryModifier || isSpecialKey)
    }
}
