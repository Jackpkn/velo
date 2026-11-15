import AppKit
import ScreenCaptureKit
import VeloCore

/// A fully-resolved description of what to capture.
enum CaptureTarget {
    case display(SCDisplay)
    case window(SCWindow)
    /// `rect` is in the display's local point space, top-left origin.
    case area(SCDisplay, rect: CGRect)
    /// Webcam only; captured with AVFoundation rather than ScreenCaptureKit.
    case camera
    /// System audio and/or microphone only. ScreenCaptureKit needs a display to
    /// tap system audio from, but no frames are recorded.
    case audio(SCDisplay)

    /// Region in global Quartz points (top-left origin). Used to normalize clicks.
    var globalRect: CGRect {
        switch self {
        case .display(let display), .audio(let display):
            return display.frame
        case .window(let window):
            return window.frame
        case .area(let display, let rect):
            return rect.offsetBy(dx: display.frame.minX, dy: display.frame.minY)
        case .camera:
            return .zero
        }
    }

    var displayID: CGDirectDisplayID? {
        switch self {
        case .display(let d), .area(let d, _), .audio(let d): d.displayID
        case .window, .camera: nil
        }
    }

    /// Whether the picture is the screen (so clicks and cursor are meaningful).
    var recordsScreen: Bool {
        switch self {
        case .display, .window, .area: true
        case .camera, .audio: false
        }
    }

    /// ScreenCaptureKit's `desktopIndependentWindow` filter records only one app window,
    /// so overlaid Velo windows (live drawing canvas, camera bubble) are captured only in Display and Area modes.
    var supportsOverlayWindows: Bool {
        switch self {
        case .display, .area: true
        case .window, .camera, .audio: false
        }
    }
}

/// Turns a `CaptureTarget` + options into ScreenCaptureKit objects.
enum CaptureSetup {
    struct Resolved {
        var filter: SCContentFilter
        var configuration: SCStreamConfiguration
        var pixelWidth: Int
        var pixelHeight: Int
        var capturesVideo: Bool
    }

    static let notificationCenterBundleID = "com.apple.notificationcenterui"
    static let finderBundleID = "com.apple.finder"

    /// - Parameter keptWindowIDs: Velo windows that *should* appear (the camera bubble).
    ///   Every other Velo window — control bar, countdown, recorder — is hidden.
    static func resolve(
        target: CaptureTarget,
        options: RecordingOptions,
        content: SCShareableContent,
        keptWindowIDs: Set<CGWindowID>
    ) -> Resolved {
        let filter: SCContentFilter
        let pointSize: CGSize

        switch target {
        case .display(let display):
            filter = displayFilter(display, options: options, content: content, keptWindowIDs: keptWindowIDs)
            pointSize = display.frame.size
        case .area(let display, let rect):
            filter = displayFilter(display, options: options, content: content, keptWindowIDs: keptWindowIDs)
            pointSize = rect.size
        case .window(let window):
            filter = SCContentFilter(desktopIndependentWindow: window)
            pointSize = window.frame.size
        case .audio(let display):
            filter = SCContentFilter(display: display, excludingWindows: [])
            pointSize = CGSize(width: 2, height: 2)
        case .camera:
            preconditionFailure("Camera recordings don't use ScreenCaptureKit")
        }

        let capturesVideo = target.recordsScreen
        let scale = CGFloat(filter.pointPixelScale)
        let width = VideoEncodingProfile.evenPixels(Double(pointSize.width * scale))
        let height = VideoEncodingProfile.evenPixels(Double(pointSize.height * scale))

        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        if case .area(_, let rect) = target {
            config.sourceRect = rect
        }
        // Audio-only: ask for the bare minimum of frames; none are written.
        config.minimumFrameInterval = capturesVideo
            ? CMTime(value: 1, timescale: CMTimeScale(options.frameRate))
            : CMTime(value: 1, timescale: 1)
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        config.colorSpaceName = CGColorSpace.sRGB
        config.queueDepth = capturesVideo ? 6 : 3
        config.showsCursor = options.showsCursor && capturesVideo
        config.scalesToFit = false

        config.capturesAudio = options.systemAudioEnabled
        config.excludesCurrentProcessAudio = true
        config.sampleRate = AudioFormat.sampleRate
        config.channelCount = AudioFormat.channels

        config.captureMicrophone = options.microphoneEnabled
        if options.microphoneEnabled, let mic = options.microphoneID {
            config.microphoneCaptureDeviceID = mic
        }

        return Resolved(filter: filter, configuration: config, pixelWidth: width, pixelHeight: height,
                        capturesVideo: capturesVideo)
    }

    /// Full-display filter that hides Velo's own UI plus anything the user chose to hide.
    private static func displayFilter(
        _ display: SCDisplay,
        options: RecordingOptions,
        content: SCShareableContent,
        keptWindowIDs: Set<CGWindowID>
    ) -> SCContentFilter {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var hiddenBundleIDs = Set(options.hiddenAppBundleIDs)
        if options.hideNotifications { hiddenBundleIDs.insert(notificationCenterBundleID) }
        let hideFinderDesktop = options.hideDesktopIcons && !hiddenBundleIDs.contains(finderBundleID)
        if hideFinderDesktop { hiddenBundleIDs.insert(finderBundleID) }

        let excludedApps = content.applications.filter { app in
            app.processID == ownPID || hiddenBundleIDs.contains(app.bundleIdentifier)
        }

        // Exceptions are windows of excluded apps that stay visible.
        var exceptions = content.windows.filter { keptWindowIDs.contains($0.windowID) }
        if hideFinderDesktop {
            // Finder's desktop icons live below the normal window layer; keep real Finder windows.
            exceptions += content.windows.filter {
                $0.owningApplication?.bundleIdentifier == finderBundleID && $0.windowLayer >= 0
            }
        }

        return SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: exceptions)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    static func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        screens.first { $0.displayID == displayID }
    }
}
