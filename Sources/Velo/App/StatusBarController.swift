import AppKit
import Combine

/// Menu bar icon + menu. Reflects recording state at a glance.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let coordinator: RecordingCoordinator
    private let showRecorder: () -> Void
    private let showLibrary: () -> Void
    private let showSettings: () -> Void
    private var cancellable: AnyCancellable?

    init(
        coordinator: RecordingCoordinator,
        showRecorder: @escaping () -> Void,
        showLibrary: @escaping () -> Void,
        showSettings: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.showRecorder = showRecorder
        self.showLibrary = showLibrary
        self.showSettings = showSettings
        super.init()

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu

        cancellable = coordinator.$phase
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in self?.updateIcon(for: phase) }
    }

    private func updateIcon(for phase: RecordingCoordinator.Phase) {
        let symbol: String
        switch phase {
        case .recording: symbol = "record.circle.fill"
        case .paused: symbol = "pause.circle.fill"
        case .finishing, .starting, .countingDown, .selectingArea: symbol = "ellipsis.circle"
        case .idle: symbol = "record.circle"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Velo")
        image?.isTemplate = phase != .recording
        if phase == .recording {
            item.button?.image = image?.withSymbolConfiguration(.init(paletteColors: [.white, .systemRed]))
        } else {
            item.button?.image = image
        }
    }

    // Rebuilt on every open so it always matches the current phase.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        switch coordinator.phase {
        case .idle:
            menu.addItem(action("New Recording…", key: "r") { [weak self] in self?.showRecorder() })
            menu.addItem(action("Quick Record Screen", key: "") { [weak self] in self?.coordinator.startRecording() })
        case .recording, .paused:
            menu.addItem(action("Stop & Save", key: "") { [weak self] in self?.coordinator.stopRecording() })
            menu.addItem(action(coordinator.phase == .paused ? "Resume" : "Pause", key: "") { [weak self] in
                self?.coordinator.togglePause()
            })
            if coordinator.canDrawOnScreen {
                menu.addItem(action("Toggle Draw on Screen", key: "") { [weak self] in
                    self?.coordinator.toggleDrawing()
                })
            }
            menu.addItem(action("Discard…", key: "") { [weak self] in self?.coordinator.confirmCancel() })
        case .countingDown, .selectingArea, .starting:
            menu.addItem(action("Cancel", key: "") { [weak self] in self?.coordinator.cancelRecording() })
        case .finishing:
            let saving = NSMenuItem(title: "Saving…", action: nil, keyEquivalent: "")
            saving.isEnabled = false
            menu.addItem(saving)
        }

        menu.addItem(.separator())
        menu.addItem(action("Open Library", key: "l") { [weak self] in self?.showLibrary() })
        menu.addItem(action("Settings…", key: ",") { [weak self] in self?.showSettings() })
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Velo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func action(_ title: String, key: String, handler: @escaping () -> Void) -> NSMenuItem {
        let target = MenuTarget(handler)
        let item = NSMenuItem(title: title, action: #selector(MenuTarget.invoke(_:)), keyEquivalent: key)
        item.target = target
        item.representedObject = target // NSMenuItem.target is weak; keep the closure alive.
        return item
    }
}
