import AppKit
import AVFoundation
import ScreenCaptureKit

/// Lists the cameras, microphones, displays and windows the user can pick from.
@MainActor
final class DeviceCatalog: ObservableObject {
    struct Option<ID: Hashable>: Identifiable, Hashable {
        var id: ID
        var name: String
    }

    @Published private(set) var cameras: [Option<String>] = []
    @Published private(set) var microphones: [Option<String>] = []
    @Published private(set) var displays: [Option<UInt32>] = []
    @Published private(set) var windows: [Option<UInt32>] = []
    /// macOS camera effects that run ML on every frame (set by the user in Control Center).
    @Published private(set) var activeCameraEffects: [String] = []

    private var observers: [NSObjectProtocol] = []

    init() {
        // Keep device lists live as cameras/mics are plugged in or removed.
        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshDevices() }
            })
        }
        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDisplays() }
        })
        refreshDevices()
        refreshDisplays()
    }

    func refreshDevices() {
        let cameraSession = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera],
            mediaType: .video,
            position: .unspecified
        )
        cameras = cameraSession.devices.map { Option(id: $0.uniqueID, name: $0.localizedName) }

        let micSession = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        microphones = micSession.devices.map { Option(id: $0.uniqueID, name: $0.localizedName) }
        refreshCameraEffects()
    }

    func refreshCameraEffects() {
        var effects: [String] = []
        if AVCaptureDevice.isPortraitEffectEnabled { effects.append("Portrait") }
        if AVCaptureDevice.isStudioLightEnabled { effects.append("Studio Light") }
        if AVCaptureDevice.isCenterStageEnabled { effects.append("Center Stage") }
        if AVCaptureDevice.reactionEffectsEnabled { effects.append("Reactions") }
        if AVCaptureDevice.isBackgroundReplacementEnabled { effects.append("Background") }
        if effects != activeCameraEffects { activeCameraEffects = effects }
    }

    /// Opens the system Video Effects panel, the only place these can be changed.
    func showCameraEffects() {
        AVCaptureDevice.showSystemUserInterface(.videoEffects)
    }

    func refreshDisplays() {
        displays = NSScreen.screens.compactMap { screen in
            guard let id = screen.displayID else { return nil }
            let size = screen.frame.size
            return Option(id: id, name: "\(screen.localizedName) — \(Int(size.width))×\(Int(size.height))")
        }
    }

    /// Requires Screen Recording permission, so it is only called when the user picks "Window".
    func refreshWindows() async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else {
            windows = []
            return
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        windows = content.windows
            .filter { window in
                window.windowLayer == 0
                    && window.frame.width >= 120 && window.frame.height >= 80
                    && window.owningApplication?.processID != ownPID
                    && !(window.title ?? "").isEmpty
            }
            .map { window in
                let app = window.owningApplication?.applicationName ?? "Unknown"
                return Option(id: window.windowID, name: "\(app) — \(window.title ?? "")")
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
