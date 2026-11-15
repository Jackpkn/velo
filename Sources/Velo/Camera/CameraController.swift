import AVFoundation

/// Runs the webcam capture session that feeds the camera bubble.
///
/// The bubble is an on-screen window, so ScreenCaptureKit records it along with
/// everything else — no compositing step, and what you see is what you get.
final class CameraController: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.velo.camera")
    private var currentInput: AVCaptureDeviceInput? // confined to `queue`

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
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        if session.canAddInput(input) {
            session.addInput(input)
            currentInput = input
        } else {
            currentInput = nil
        }
    }
}
