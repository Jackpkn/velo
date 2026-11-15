import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI
import VeloCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = OptionsStore()
    private let library = RecordingLibrary()
    private let catalog = DeviceCatalog()
    private lazy var coordinator = RecordingCoordinator(store: store, library: library)
    private let sharing = SharingSettings()
    private lazy var libraryModel = LibraryModel(library: library, sharing: sharing)

    private var statusBar: StatusBarController?
    private var recorderWindow: NSWindow?
    private var libraryWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var hotKeys: [HotKey] = []
    private var windowObservers: [NSObjectProtocol] = []

    private static let showRecorderNotification = Notification.Name("app.velo.Velo.showRecorder")

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single instance: a second launch (e.g. from another copy of the app)
        // asks the running one to show itself and quits, instead of doubling up
        // menu bar icons, hotkeys and camera sessions.
        let bundleID = Bundle.main.bundleIdentifier ?? "app.velo.Velo"
        if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains(where: { $0 != .current }) {
            DistributedNotificationCenter.default().postNotificationName(
                Self.showRecorderNotification, object: nil, userInfo: nil, deliverImmediately: true
            )
            NSApp.terminate(nil)
            return
        }
        windowObservers.append(DistributedNotificationCenter.default().addObserver(
            forName: Self.showRecorderNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.showRecorder() }
        })

        NSApp.setActivationPolicy(.accessory)

        try? library.prepare()
        library.removeStaleCaptures()

        coordinator.onWillStartCapture = { [weak self] in
            self?.recorderWindow?.orderOut(nil)
            self?.coordinator.setCameraPreview(active: false)
        }
        coordinator.onRecordingSaved = { [weak self] recording in
            self?.showLibrary(selecting: recording.url)
        }

        statusBar = StatusBarController(
            coordinator: coordinator,
            showRecorder: { [weak self] in self?.showRecorder() },
            showLibrary: { [weak self] in self?.showLibrary() },
            showSettings: { [weak self] in self?.showSettings() }
        )
        windowObservers.append(NotificationCenter.default.addObserver(
            forName: .veloOpenSharingSettings, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.showSettings() }
        })

        registerHotKeys()
        showRecorder()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showRecorder()
        return true
    }

    /// `velo://record`, `velo://stop`, `velo://pause`, `velo://library`, `velo://settings`
    /// for Shortcuts, Raycast, Alfred and scripts.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "velo" {
            switch url.host ?? url.path {
            case "record": coordinator.startRecording()
            case "stop": coordinator.stopRecording()
            case "toggle": coordinator.toggleRecording()
            case "pause": coordinator.togglePause()
            case "library": showLibrary()
            case "settings": showSettings()
            default: showRecorder()
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard coordinator.phase.isCapturing else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "A recording is in progress"
        alert.informativeText = "Stop and save it before quitting?"
        alert.addButton(withTitle: "Stop & Save")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            coordinator.stopRecording()
        }
        return .terminateCancel
    }

    // MARK: - Hot keys

    private func registerHotKeys() {
        let modifiers = optionKey | shiftKey
        if let toggle = HotKey(keyCode: kVK_ANSI_R, modifiers: modifiers, handler: { [weak self] in
            self?.coordinator.toggleRecording()
        }) {
            hotKeys.append(toggle)
        }
        if let pause = HotKey(keyCode: kVK_ANSI_P, modifiers: modifiers, handler: { [weak self] in
            self?.coordinator.togglePause()
        }) {
            hotKeys.append(pause)
        }
    }

    // MARK: - Windows

    func showRecorder() {
        guard coordinator.phase.isIdle else { return }
        let window = recorderWindow ?? makeWindow(
            title: "New Recording",
            content: RecorderView(
                store: store,
                catalog: catalog,
                coordinator: coordinator,
                openLibrary: { [weak self] in self?.showLibrary() }
            ),
            style: [.titled, .closable, .miniaturizable],
            onClose: { [weak self] in self?.coordinator.setCameraPreview(active: false) }
        )
        recorderWindow = window
        catalog.refreshDevices()
        present(window)
        coordinator.setCameraPreview(active: true)
    }

    func showLibrary(selecting url: URL? = nil) {
        libraryModel.reload(selecting: url)
        let window = libraryWindow ?? makeWindow(
            title: "Velo Library",
            content: LibraryView(model: libraryModel, newRecording: { [weak self] in self?.showRecorder() }),
            style: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            onClose: nil
        )
        window.setFrameAutosaveName("VeloLibrary")
        libraryWindow = window
        present(window)
    }

    func showSettings() {
        let window = settingsWindow ?? makeWindow(
            title: "Velo Settings",
            content: SharingSettingsView(settings: sharing),
            style: [.titled, .closable],
            onClose: nil
        )
        settingsWindow = window
        present(window)
    }

    private func present(_ window: NSWindow) {
        if !window.isVisible { window.center() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow<Content: View>(
        title: String,
        content: Content,
        style: NSWindow.StyleMask,
        onClose: (() -> Void)?
    ) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.styleMask = style
        window.isReleasedWhenClosed = false
        if let onClose {
            windowObservers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { _ in
                MainActor.assumeIsolated { onClose() }
            })
        }
        return window
    }
}
