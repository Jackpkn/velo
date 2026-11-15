import AVFoundation

/// Runs the webcam capture session that feeds the camera bubble.
///
/// The bubble is an on-screen window, so ScreenCaptureKit records it along with
/// everything else — no compositing step, and what you see is what you get.
final class CameraController: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.velo.camera")
    private var currentInput: AVCaptureDeviceInput? // confined to `queue`

    /// The largest bubble is 320pt = 640px on Retina. Anything bigger is wasted work.
    private static let targetShortSide: Int32 = 720
    private static let frameRate: Int32 = 30

    func start(deviceID: String?) {
        queue.async { [self] in
            configure(deviceID: deviceID)
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure(deviceID: String?) {
        let device = deviceID.flatMap(AVCaptureDevice.init(uniqueID:)) ?? AVCaptureDevice.default(for: .video)
        guard let device, device.uniqueID != currentInput?.device.uniqueID,
              let input = try? AVCaptureDeviceInput(device: device)
        else { return }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if let currentInput { session.removeInput(currentInput) }
        guard session.canAddInput(input) else {
            currentInput = nil
            return
        }
        session.addInput(input)
        currentInput = input
        applyEfficientFormat(to: device)
    }

    /// Picks the smallest format that still covers the bubble at 30 fps. Cameras
    /// often default to 1080p+ at up to 60 fps, which costs several times the
    /// CPU and memory for no visible gain in a 640px circle.
    private func applyEfficientFormat(to device: AVCaptureDevice) {
        let candidates = device.formats.filter { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let supports30 = format.videoSupportedFrameRateRanges.contains {
                $0.minFrameRate <= Double(Self.frameRate) && $0.maxFrameRate >= Double(Self.frameRate)
            }
            return min(size.width, size.height) >= Self.targetShortSide && supports30
        }
        let best = candidates.min { a, b in
            let sa = CMVideoFormatDescriptionGetDimensions(a.formatDescription)
            let sb = CMVideoFormatDescriptionGetDimensions(b.formatDescription)
            return Int(sa.width) * Int(sa.height) < Int(sb.width) * Int(sb.height)
        }

        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if let best {
            device.activeFormat = best // implicitly switches the session to .inputPriority
        } else if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        }
        let frameDuration = CMTime(value: 1, timescale: Self.frameRate)
        if device.activeFormat.videoSupportedFrameRateRanges.contains(where: {
            $0.minFrameRate <= Double(Self.frameRate) && $0.maxFrameRate >= Double(Self.frameRate)
        }) {
            device.activeVideoMinFrameDuration = frameDuration
            device.activeVideoMaxFrameDuration = frameDuration
        }
    }
}
