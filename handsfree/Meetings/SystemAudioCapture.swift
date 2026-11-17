@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import ScreenCaptureKit

nonisolated enum SystemAudioError: LocalizedError {
    case noDisplay
    case notAllowed

    var errorDescription: String? {
        switch self {
        case .noDisplay: "No display to capture system audio from"
        case .notAllowed: "Screen & System Audio Recording isn't allowed"
        }
    }
}

/// What the other people on a call say: the Mac's output audio via ScreenCaptureKit.
/// Our own sounds are excluded. Buffers arrive on a background queue, already converted.
nonisolated final class SystemAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "handsfree.system-audio")
    private var targetFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var onBuffer: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var onLevel: (@Sendable (Float) -> Void)?

    static var isAllowed: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Shows the system prompt the first time; later it only opens nothing and returns the state.
    @discardableResult
    static func requestAccess() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    func start(
        targetFormat: AVAudioFormat,
        onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void
    ) async throws {
        guard Self.isAllowed else { throw SystemAudioError.notAllowed }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw SystemAudioError.noDisplay }

        self.targetFormat = targetFormat
        self.onBuffer = onBuffer
        self.onLevel = onLevel

        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48_000
        configuration.channelCount = 1
        // Audio is all we want; keep the video side as small and slow as it goes.
        configuration.width = 2
        configuration.height = 2
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
        onBuffer = nil
        onLevel = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid, let targetFormat,
              var description = sampleBuffer.formatDescription?.audioStreamBasicDescription,
              let format = AVAudioFormat(streamDescription: &description) else { return }

        if converter?.inputFormat != format {
            converter = AVAudioConverter(from: format, to: targetFormat)
        }
        guard let converter else { return }
        let ratio = targetFormat.sampleRate / format.sampleRate

        try? sampleBuffer.withAudioBufferList { list, _ in
            guard let pcm = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list.unsafePointer) else { return }
            onLevel?(AudioCapture.level(of: pcm))
            if let output = AudioConversion.convert(pcm, with: converter, ratio: ratio) {
                onBuffer?(output)
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        self.stream = nil
    }
}
