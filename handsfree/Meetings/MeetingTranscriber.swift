@preconcurrency import AVFoundation
import CoreMedia
import Speech

/// One live, long-form transcription stream for one audio source (the mic, or the call).
/// Uses SpeechTranscriber, which is built for long conversations.
final class MeetingTranscriber {
    /// Text for a stretch of audio. Volatile results are replaced; final ones are kept.
    struct Result {
        var text: String
        /// Seconds from the start of this stream.
        var start: TimeInterval
        var isFinal: Bool
    }

    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?

    /// The locale to use: the Mac's language if SpeechTranscriber has it, else US English.
    static func locale() async -> Locale? {
        for candidate in [Locale.current, Locale(identifier: "en-US")] {
            if let match = await SpeechTranscriber.supportedLocale(equivalentTo: candidate) {
                return match
            }
        }
        return nil
    }

    /// Downloads the long-form model for this locale if it isn't on the Mac yet.
    static func installAssets(locale: Locale) async throws {
        let modules = [makeTranscriber(locale: locale)]
        if await AssetInventory.status(forModules: modules) != .installed,
           let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            try await request.downloadAndInstall()
        }
    }

    private static func makeTranscriber(locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],
            attributeOptions: [.audioTimeRange]
        )
    }

    /// Starts the stream. Returns the format to feed and a function that feeds it from any thread.
    func start(
        locale: Locale,
        hints: [String],
        onResult: @escaping (Result) -> Void
    ) async throws -> (format: AVAudioFormat, feed: @Sendable (AVAudioPCMBuffer) -> Void) {
        let transcriber = Self.makeTranscriber(locale: locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechEngineError.unsupported
        }
        let analyzer = SpeechAnalyzer(
            modules: [transcriber],
            options: .init(priority: .userInitiated, modelRetention: .lingering)
        )
        if !hints.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = hints
            try? await analyzer.setContext(context)
        }

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        self.analyzer = analyzer
        self.continuation = continuation

        resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    let start = result.range.start.isNumeric ? result.range.start.seconds : 0
                    onResult(Result(text: String(result.text.characters), start: start, isFinal: result.isFinal))
                }
            } catch {
                // The stream ends with an error when the analyzer is cancelled.
            }
        }

        try await analyzer.start(inputSequence: stream)
        return (format, { buffer in continuation.yield(AnalyzerInput(buffer: buffer)) })
    }

    /// Finishes the audio and waits for the last words.
    func finish() async {
        guard let analyzer else { return }
        continuation?.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        clear()
    }

    func cancel() async {
        guard let analyzer else { return }
        continuation?.finish()
        resultsTask?.cancel()
        clear()
        await analyzer.cancelAndFinishNow()
    }

    private func clear() {
        analyzer = nil
        continuation = nil
        resultsTask = nil
    }
}
