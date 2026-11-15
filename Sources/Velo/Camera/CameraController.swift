import AVFoundation
import VeloCore

/// Runs the webcam capture session: it feeds the camera bubble preview and,
/// in Camera mode, records full-frame video + microphone into a `CaptureWriter`.
///
/// In screen modes the bubble is an on-screen window, so ScreenCaptureKit
/// records it along with everything else — no compositing step.
final class CameraController: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.velo.camera")

    // Confined to `queue`.
    private var currentInput: AVCaptureDeviceInput?
    private var microphoneInput: AVCaptureDeviceInput?
    private var videoOutput: AVCaptureVideoDataOutput?
    private var audioOutput: AVCaptureAudioDataOutput?
    private var sink: SampleSink?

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
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in
            guard sink == nil else { return } // never stop under an active recording
            if session.isRunning { session.stopRunning() }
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

                let sink = SampleSink(writer: writer)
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
                }
                session.commitConfiguration()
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
}

/// Forwards one recording's camera and microphone samples to its writer.
/// Immutable, so it is safe to call from the writer's queue.
private final class SampleSink: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    let writer: CaptureWriter

    init(writer: CaptureWriter) {
        self.writer = writer
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output is AVCaptureVideoDataOutput {
            writer.appendVideo(sampleBuffer)
        } else {
            writer.appendAudio(sampleBuffer, from: .microphone)
        }
    }
}
