import AppKit
import ScreenCaptureKit
import VeloCore

/// A fully-resolved description of what to capture.
enum CaptureTarget {
    case display(SCDisplay)
    case window(SCWindow)
    /// `rect` is in the display's local point space, top-left origin.
    case area(SCDisplay, rect: CGRect)

    /// Region in global Quartz points (top-left origin). Used to normalize clicks.
    var globalRect: CGRect {
        switch self {
        case .display(let display):
            return display.frame
        case .window(let window):
            return window.frame
        case .area(let display, let rect):
            return rect.offsetBy(dx: display.frame.minX, dy: display.frame.minY)
        }
    }

    var displayID: CGDirectDisplayID? {
        switch self {
        case .display(let d), .area(let d, _): d.displayID
        case .window: nil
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
    }

    /// - Parameter excludedWindowIDs: Velo's own UI (control bar etc.) that must not appear in the video.
    ///   The camera bubble is deliberately *not* excluded so it is burned into the recording.
    static func resolve(
        target: CaptureTarget,
        options: RecordingOptions,
        content: SCShareableContent,
        excludedWindowIDs: Set<CGWindowID>
    ) -> Resolved {
        let excludedWindows = content.windows.filter { excludedWindowIDs.contains($0.windowID) }
        let filter: SCContentFilter
        let pointSize: CGSize

        switch target {
        case .display(let display):
            filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
            pointSize = display.frame.size
        case .area(let display, let rect):
            filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
            pointSize = rect.size
        case .window(let window):
            filter = SCContentFilter(desktopIndependentWindow: window)
            pointSize = window.frame.size
        }

        let scale = CGFloat(filter.pointPixelScale)
        let width = VideoEncodingProfile.evenPixels(Double(pointSize.width * scale))
        let height = VideoEncodingProfile.evenPixels(Double(pointSize.height * scale))

        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        if case .area(_, let rect) = target {
            config.sourceRect = rect
        }
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.frameRate))
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        config.colorSpaceName = CGColorSpace.sRGB
        config.queueDepth = 6
        config.showsCursor = options.showsCursor
        config.scalesToFit = false

        config.capturesAudio = options.systemAudioEnabled
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2

        config.captureMicrophone = options.microphoneEnabled
        if options.microphoneEnabled, let mic = options.microphoneID {
            config.microphoneCaptureDeviceID = mic
        }

        return Resolved(filter: filter, configuration: config, pixelWidth: width, pixelHeight: height)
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
