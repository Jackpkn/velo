import AVFoundation
import CoreImage
import CoreMedia
import VeloCore
import Vision

/// Normalized face bounding-box summary from a camera frame in Vision coordinates
/// (`center` in `0...1`, origin bottom-left) plus the frame aspect ratio (`width / height`).
struct FaceFramingObservation: Sendable, Equatable {
    var center: CGPoint
    var faceWidth: CGFloat
    var aspectRatio: CGFloat
}

/// Runs the webcam capture session: it feeds the camera bubble preview and,
/// in Camera mode, records full-frame video + microphone into a `CaptureWriter`.
///
/// In screen modes the bubble is an on-screen window, so ScreenCaptureKit
/// records it along with everything else — no compositing step.
final class CameraController: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.velo.camera")
    private let visionQueue = DispatchQueue(label: "app.velo.camera.vision", qos: .utility)

    // Confined to `queue`.
    private var currentInput: AVCaptureDeviceInput?
    private var microphoneInput: AVCaptureDeviceInput?
    private var videoOutput: AVCaptureVideoDataOutput?
    private var previewVideoOutput: AVCaptureVideoDataOutput?
    private var audioOutput: AVCaptureAudioDataOutput?
    private var sink: SampleSink?
    private var previewSink: FaceTrackingSink?
    private var autoFrameEnabled = true
    private var backgroundBlurEnabled = false

    /// Called on `visionQueue` (~6 Hz) when face tracking is active, or `nil` when no face is in frame.
    var onFaceObservation: (@Sendable (FaceFramingObservation?) -> Void)?
    /// Called on `visionQueue` when virtual background blur is active for the preview bubble.
    var onBlurredPreviewFrame: (@Sendable (CGImage?) -> Void)?
    private let faceDetector = ThrottledFaceDetector()
    private let segmenter = PersonBlurProcessor()

    /// The largest bubble is 320pt = 640px on Retina. Anything bigger is wasted work.
    private static let previewShortSide: Int32 = 720
    /// Camera-mode recordings are the whole picture, so use proper HD.
    private static let recordingShortSide: Int32 = 1080
    private static let frameRate: Int32 = 30

    /// Clock the session stamps samples with; pause/stop times must use the same one.
    var clock: CMClock { session.synchronizationClock ?? CMClockGetHostTimeClock() }

    func start(deviceID: String?) {
        queue.async { [self] in
            configure(deviceID: deviceID)
            ensurePreviewFaceOutputAttached()
            if let device = currentInput?.device {
                applyAutoFraming(to: device)
            }
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in
            guard sink == nil else { return } // never stop under an active recording
            if session.isRunning { session.stopRunning() }
            detachPreviewFaceOutput()
        }
    }

    func setAutoFrame(_ enabled: Bool) {
        queue.async { [self] in
            autoFrameEnabled = enabled
            if let device = currentInput?.device {
                applyAutoFraming(to: device)
            }
            if enabled || backgroundBlurEnabled {
                if sink == nil && session.isRunning {
                    ensurePreviewFaceOutputAttached()
                }
            } else {
                detachPreviewFaceOutput()
            }
            if !enabled {
                onFaceObservation?(nil)
            }
        }
    }

    func setBackgroundBlur(_ enabled: Bool) {
        queue.async { [self] in
            backgroundBlurEnabled = enabled
            if enabled || autoFrameEnabled {
                if sink == nil && session.isRunning {
                    ensurePreviewFaceOutputAttached()
                }
            } else {
                detachPreviewFaceOutput()
            }
            if !enabled {
                onBlurredPreviewFrame?(nil)
            }
        }
    }

    // MARK: - Camera-mode recording

    enum RecordingError: LocalizedError {
        case noCamera
        case cannotConfigure

        var errorDescription: String? {
            switch self {
            case .noCamera: "No camera is available. Connect a camera or check Camera permission."
            case .cannotConfigure: "The camera couldn't be set up for recording."
            }
        }
    }

    /// Switches the camera to HD and returns the frame size the writer must use.
    func prepareForRecording(deviceID: String?) async throws -> CMVideoDimensions {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                configure(deviceID: deviceID)
                guard let device = currentInput?.device else {
                    continuation.resume(throwing: RecordingError.noCamera)
                    return
                }
                session.beginConfiguration()
                applyFormat(to: device, shortSide: Self.recordingShortSide)
                applyAutoFraming(to: device)
                session.commitConfiguration()
                if !session.isRunning { session.startRunning() }
                continuation.resume(returning: CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription))
            }
        }
    }

    /// Starts delivering camera frames (and microphone audio) to `writer`.
    func startRecording(to writer: CaptureWriter, microphoneID: String?, includeMicrophone: Bool) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                session.beginConfiguration()
                defer { session.commitConfiguration() }

                // Detach the preview face-tracking output first so we never exceed
                // macOS's single AVCaptureVideoDataOutput limit per capture session.
                if let previewVideoOutput {
                    session.removeOutput(previewVideoOutput)
                    self.previewVideoOutput = nil
                    previewSink = nil
                }

                let sink = SampleSink(writer: writer, onVideoFrame: { [weak self] buffer in
                    self?.processFrameForAutoFraming(buffer)
                })
                self.sink = sink
                let video = AVCaptureVideoDataOutput()
                video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
                video.alwaysDiscardsLateVideoFrames = true
                video.setSampleBufferDelegate(sink, queue: writer.queue)
                guard session.canAddOutput(video) else {
                    self.sink = nil
                    continuation.resume(throwing: RecordingError.cannotConfigure)
                    return
                }
                session.addOutput(video)
                videoOutput = video

                if includeMicrophone,
                   let mic = microphoneID.flatMap(AVCaptureDevice.init(uniqueID:)) ?? AVCaptureDevice.default(for: .audio),
                   let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) {
                    session.addInput(input)
                    microphoneInput = input
                    let audio = AVCaptureAudioDataOutput()
                    // Normalize to the writer's format regardless of the mic's native layout.
                    audio.audioSettings = [
                        AVFormatIDKey: kAudioFormatLinearPCM,
                        AVSampleRateKey: AudioFormat.sampleRate,
                        AVNumberOfChannelsKey: AudioFormat.channels,
                        AVLinearPCMBitDepthKey: 32,
                        AVLinearPCMIsFloatKey: true,
                        AVLinearPCMIsNonInterleaved: false,
                    ]
                    audio.setSampleBufferDelegate(sink, queue: writer.queue)
                    if session.canAddOutput(audio) {
                        session.addOutput(audio)
                        audioOutput = audio
                    }
                }
                continuation.resume()
            }
        }
    }

    /// Detaches recording outputs and goes back to the light preview format.
    func stopRecording() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                session.beginConfiguration()
                if let videoOutput { session.removeOutput(videoOutput) }
                if let audioOutput { session.removeOutput(audioOutput) }
                if let microphoneInput { session.removeInput(microphoneInput) }
                videoOutput = nil
                audioOutput = nil
                microphoneInput = nil
                sink = nil
                if let device = currentInput?.device {
                    applyFormat(to: device, shortSide: Self.previewShortSide)
                    applyAutoFraming(to: device)
                }
                session.commitConfiguration()
                ensurePreviewFaceOutputAttached()
                continuation.resume()
            }
        }
    }

    // MARK: - Configuration (on `queue`)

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
        applyFormat(to: device, shortSide: Self.previewShortSide)
    }

    /// Picks the smallest format whose short side is at least `shortSide` at 30 fps.
    /// Cameras often default to their maximum resolution at up to 60 fps, which
    /// costs several times the CPU and memory for no visible gain.
    private func applyFormat(to device: AVCaptureDevice, shortSide: Int32) {
        func supports30(_ format: AVCaptureDevice.Format) -> Bool {
            format.videoSupportedFrameRateRanges.contains {
                $0.minFrameRate <= Double(Self.frameRate) && $0.maxFrameRate >= Double(Self.frameRate)
            }
        }
        func area(_ format: AVCaptureDevice.Format) -> Int {
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return Int(size.width) * Int(size.height)
        }
        let usable = device.formats.filter(supports30)
        let bigEnough = usable.filter {
            let size = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            return min(size.width, size.height) >= shortSide
        }
        // Fall back to the largest available if the camera can't reach the target.
        let best = bigEnough.min { area($0) < area($1) } ?? usable.max { area($0) < area($1) }

        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if let best { device.activeFormat = best }
        if supports30(device.activeFormat) {
            let frameDuration = CMTime(value: 1, timescale: Self.frameRate)
            device.activeVideoMinFrameDuration = frameDuration
            device.activeVideoMaxFrameDuration = frameDuration
        }
    }

    private func applyAutoFraming(to device: AVCaptureDevice) {
        if device.activeFormat.isCenterStageSupported {
            // Cooperative mode lets Velo manage Center Stage without overriding Control Center.
            AVCaptureDevice.centerStageControlMode = .cooperative
            AVCaptureDevice.isCenterStageEnabled = autoFrameEnabled
        }

        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
    }

    private func ensurePreviewFaceOutputAttached() {
        guard autoFrameEnabled || backgroundBlurEnabled, sink == nil, previewVideoOutput == nil else { return }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        output.alwaysDiscardsLateVideoFrames = true
        let tracker = FaceTrackingSink { [weak self] buffer in
            self?.processFrameForAutoFraming(buffer)
        }
        output.setSampleBufferDelegate(tracker, queue: visionQueue)
        session.beginConfiguration()
        if session.canAddOutput(output) {
            session.addOutput(output)
            previewVideoOutput = output
            previewSink = tracker
        }
        session.commitConfiguration()
    }

    private func detachPreviewFaceOutput() {
        guard let previewVideoOutput else { return }
        session.beginConfiguration()
        session.removeOutput(previewVideoOutput)
        self.previewVideoOutput = nil
        previewSink = nil
        session.commitConfiguration()
    }

    private func processFrameForAutoFraming(_ sampleBuffer: CMSampleBuffer) {
        if autoFrameEnabled {
            faceDetector.processIfDue(sampleBuffer, on: visionQueue) { [weak self] observation in
                self?.onFaceObservation?(observation)
            }
        }
        if backgroundBlurEnabled,
           let cgImage = segmenter.blurBackground(in: sampleBuffer) {
            onBlurredPreviewFrame?(cgImage)
        }
    }
}

/// Forwards one recording's camera and microphone samples to its writer.
/// Immutable, so it is safe to call from the writer's queue.
private final class SampleSink: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    let writer: CaptureWriter
    let onVideoFrame: (CMSampleBuffer) -> Void

    init(writer: CaptureWriter, onVideoFrame: @escaping (CMSampleBuffer) -> Void) {
        self.writer = writer
        self.onVideoFrame = onVideoFrame
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output is AVCaptureVideoDataOutput {
            writer.appendVideo(sampleBuffer)
            onVideoFrame(sampleBuffer)
        } else {
            writer.appendAudio(sampleBuffer, from: .microphone)
        }
    }
}

private final class FaceTrackingSink: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let onFrame: (CMSampleBuffer) -> Void

    init(onFrame: @escaping (CMSampleBuffer) -> Void) {
        self.onFrame = onFrame
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        onFrame(sampleBuffer)
    }
}

/// Rate-limits Vision face-rectangle detection (~6 Hz) with a single in-flight guard so
/// preview/recording pixel buffers are never back-pressured.
private final class ThrottledFaceDetector: @unchecked Sendable {
    private let lock = NSLock()
    private var lastProcessedTime: CFAbsoluteTime = 0
    private var isBusy = false
    private let minInterval: CFAbsoluteTime = 0.16

    func processIfDue(
        _ sampleBuffer: CMSampleBuffer,
        on queue: DispatchQueue,
        completion: @escaping @Sendable (FaceFramingObservation?) -> Void
    ) {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        guard !isBusy, (now - lastProcessedTime) >= minInterval else {
            lock.unlock()
            return
        }
        isBusy = true
        lastProcessedTime = now
        lock.unlock()

        queue.async { [weak self] in
            defer {
                self?.lock.lock()
                self?.isBusy = false
                self?.lock.unlock()
            }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
            let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
            guard width > 0, height > 0 else { return }

            let request = VNDetectFaceRectanglesRequest()
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
            do {
                try handler.perform([request])
            } catch {
                return
            }
            guard let faces = request.results, !faces.isEmpty else {
                completion(nil)
                return
            }
            // Pick the most prominent face so background bystanders don't hijack framing.
            let primary = faces.max { ($0.boundingBox.width * $0.boundingBox.height) < ($1.boundingBox.width * $1.boundingBox.height) }!
            let box = primary.boundingBox
            // Weight center slightly upper-center of box to keep eyes comfortably framed inside the circle.
            let targetCenter = CGPoint(x: box.midX, y: box.minY + box.height * 0.56)
            completion(FaceFramingObservation(center: targetCenter, faceWidth: box.width, aspectRatio: width / height))
        }
    }
}

/// Generates background-blurred camera frames via `VNGeneratePersonSegmentationRequest`.
private final class PersonBlurProcessor: @unchecked Sendable {
    private let ciContext = CIContext(options: [.cacheIntermediates: true])
    private let lock = NSLock()
    private var lastProcessed: CFAbsoluteTime = 0
    private let request: VNGeneratePersonSegmentationRequest = {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .balanced
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return req
    }()

    func blurBackground(in sampleBuffer: CMSampleBuffer) -> CGImage? {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        guard now - lastProcessed >= 0.04 else { // ~24 fps cap
            lock.unlock()
            return nil
        }
        lastProcessed = now
        lock.unlock()

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return nil }
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        guard (try? handler.perform([request])) != nil,
              let maskBuffer = request.results?.first?.pixelBuffer else {
            return nil
        }

        let input = CIImage(cvPixelBuffer: pixelBuffer)
        let ext = input.extent
        guard ext.width > 0, ext.height > 0 else { return nil }

        let rawMask = CIImage(cvPixelBuffer: maskBuffer)
        let sx = ext.width / max(rawMask.extent.width, 1)
        let sy = ext.height / max(rawMask.extent.height, 1)
        let mask = rawMask.transformed(by: CGAffineTransform(scaleX: sx, y: sy))

        let blurredBg = input
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 16)
            .cropped(to: ext)

        let blended = input.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: blurredBg,
            kCIInputMaskImageKey: mask,
        ])
        return ciContext.createCGImage(blended, from: ext)
    }
}
