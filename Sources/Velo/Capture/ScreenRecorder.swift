import CoreMedia
import ScreenCaptureKit
import VeloCore

/// Owns an `SCStream` and forwards complete frames and audio to a `CaptureWriter`.
final class ScreenRecorder: NSObject {
    private let writer: CaptureWriter
    private var stream: SCStream?

    /// Called on an arbitrary queue if the system stops the stream (e.g. the
    /// captured window closed or permission was revoked).
    var onStreamError: ((Error) -> Void)?

    init(writer: CaptureWriter) {
        self.writer = writer
    }

    func start(filter: SCContentFilter, configuration: SCStreamConfiguration, capturesVideo: Bool = true) async throws {
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        if capturesVideo {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: writer.queue)
        }
        if configuration.capturesAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: writer.queue)
        }
        if configuration.captureMicrophone {
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: writer.queue)
        }
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        do {
            try await stream.stopCapture()
        } catch {
            // Already stopped by the system; nothing left to clean up.
        }
    }
}

extension ScreenRecorder: SCStreamOutput {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        switch type {
        case .screen:
            guard sampleBuffer.isCompleteScreenFrame else { return }
            writer.appendVideo(sampleBuffer)
        case .audio:
            writer.appendAudio(sampleBuffer, from: .system)
        case .microphone:
            writer.appendAudio(sampleBuffer, from: .microphone)
        @unknown default:
            break
        }
    }
}

extension ScreenRecorder: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStreamError?(error)
    }
}

private extension CMSampleBuffer {
    /// ScreenCaptureKit also emits idle/blank status frames without pixel data.
    var isCompleteScreenFrame: Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(self, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let rawStatus = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: rawStatus)
        else { return false }
        return status == .complete
    }
}
