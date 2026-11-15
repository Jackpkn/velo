import AppKit
import CoreGraphics
import CoreMedia
import Foundation
import VeloCore

/// Tracks the active application, front window title, and (for supported browsers)
/// the active tab URL while recording, so Velo can build rich AI agent prompts.
@MainActor
final class AgentContextTracker {
    private(set) var samples: [RawContextSample] = []

    private var workspaceObserver: NSObjectProtocol?
    private let browserQueue = DispatchQueue(label: "app.velo.browser-url", qos: .utility)
    private var browserAutomationBlocked = false
    private var lastURLFetchAt: Date = .distantPast
    private var isFetchingURL = false
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private static let chromiumBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "com.vivaldi.Vivaldi",
    ]
    private static let safariBundleID = "com.apple.Safari"

    func start() {
        stop()
        samples.removeAll()
        browserAutomationBlocked = false
        lastURLFetchAt = .distantPast

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.captureNow(triggerURLFetch: true) }
        }
        captureNow(triggerURLFetch: true)
    }

    func stop() {
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
    }

    func captureNow(at hostTime: CMTime = CMClockGetTime(CMClockGetHostTimeClock()), triggerURLFetch: Bool = false) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ownPID else { return }

        let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown App"
        let bundleID = app.bundleIdentifier
        let windowTitle = frontWindowTitle(for: app.processIdentifier)

        let existingSameWithoutURL = samples.last.map {
            $0.appName == appName && $0.bundleID == bundleID && $0.windowTitle == windowTitle
        } ?? false

        if !existingSameWithoutURL {
            samples.append(RawContextSample(
                hostTime: hostTime,
                appName: appName,
                bundleID: bundleID,
                windowTitle: windowTitle,
                url: nil
            ))
        }

        if triggerURLFetch || !existingSameWithoutURL, let bundleID, isSupportedBrowser(bundleID) {
            fetchBrowserURLIfNeeded(bundleID: bundleID, appName: appName, windowTitle: windowTitle, hostTime: hostTime)
        }
    }

    // MARK: - Window Title & Browser URL

    private func frontWindowTitle(for pid: pid_t) -> String? {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        for entry in list {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid else { continue }
            let layer = entry[kCGWindowLayer as String] as? Int ?? 0
            guard layer == 0 else { continue }
            if let title = entry[kCGWindowName as String] as? String,
               !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return title
            }
        }
        return nil
    }

    private func isSupportedBrowser(_ bundleID: String) -> Bool {
        bundleID == Self.safariBundleID || Self.chromiumBundleIDs.contains(bundleID)
    }

    private func fetchBrowserURLIfNeeded(
        bundleID: String,
        appName: String,
        windowTitle: String?,
        hostTime: CMTime
    ) {
        guard !browserAutomationBlocked, !isFetchingURL else { return }
        let now = Date()
        guard now.timeIntervalSince(lastURLFetchAt) >= 0.8 else { return }
        lastURLFetchAt = now
        isFetchingURL = true

        let source = appleScriptSource(for: bundleID)
        browserQueue.async { [weak self] in
            var errorInfo: NSDictionary?
            let script = NSAppleScript(source: source)
            let result = script?.executeAndReturnError(&errorInfo)
            let urlString = result?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let errorCode = (errorInfo?[NSAppleScript.errorNumber] as? Int) ?? 0

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isFetchingURL = false
                if errorCode == -1743 { // errAEEventNotPermitted
                    self.browserAutomationBlocked = true
                    return
                }
                guard let urlString, !urlString.isEmpty else { return }
                // Avoid recording if user already switched apps.
                guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID else { return }

                if var last = self.samples.last,
                   last.bundleID == bundleID,
                   last.windowTitle == windowTitle,
                   last.url == nil {
                    last.url = urlString
                    self.samples[self.samples.count - 1] = last
                } else if self.samples.last?.url != urlString || self.samples.last?.bundleID != bundleID {
                    self.samples.append(RawContextSample(
                        hostTime: hostTime,
                        appName: appName,
                        bundleID: bundleID,
                        windowTitle: windowTitle,
                        url: urlString
                    ))
                }
            }
        }
    }

    private func appleScriptSource(for bundleID: String) -> String {
        if bundleID == Self.safariBundleID {
            return """
            tell application "Safari"
                if (count of documents) > 0 then return URL of front document
            end tell
            """
        }
        return """
        tell application id "\(bundleID)"
            if (count of windows) > 0 then return URL of active tab of front window
        end tell
        """
    }
}
