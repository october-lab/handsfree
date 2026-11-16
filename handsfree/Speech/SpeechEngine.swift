import AVFoundation
import CoreMedia
import Foundation
import Observation
import Speech

enum SpeechModelStatus: Equatable {
    case unknown
    case unsupported
    case needsDownload
    case downloading(Double)
    case ready
}

nonisolated enum SpeechEngineError: LocalizedError {
    case notReady
    case unsupported

    var errorDescription: String? {
        switch self {
        case .notReady: "Speech model isn't ready yet"
        case .unsupported: "Speech recognition isn't available for your language"
        }
    }
}

/// Where the audio capture sends converted buffers for the running session.
nonisolated struct SpeechSessionInput: @unchecked Sendable {
    let format: AVAudioFormat
    let feed: @Sendable (AVAudioPCMBuffer) -> Void
}

/// The speech-to-text step. Kept behind a protocol so another engine (WhisperKit, say)
/// can replace Apple's without touching the session controller.
protocol TranscriptionEngine: AnyObject {
    var status: SpeechModelStatus { get }
    var localeIdentifier: String? { get }
    /// Name of the recogniser in use, for the debug log.
    var modelName: String? { get }
    func prepare() async
    func downloadModel() async throws
    /// `onPartial` gets the whole live transcript; `onFinal` gets each phrase once, in order, when it settles.
    func start(
        contextualStrings: [String],
        onPartial: @escaping (String) -> Void,
        onFinal: @escaping (String) -> Void
    ) async throws -> SpeechSessionInput
    func finish() async throws -> String
    func cancel() async
}

/// Apple's on-device SpeechAnalyzer. Prefers DictationTranscriber, which writes emails and
/// short dictation better, and falls back to SpeechTranscriber.
@Observable
final class AppleSpeechEngine: TranscriptionEngine {
    private enum ModuleKind {
        case speech, dictation
    }

    private enum Module {
        case speech(SpeechTranscriber)
        case dictation(DictationTranscriber)

        var module: any SpeechModule {
            switch self {
            case .speech(let transcriber): transcriber
            case .dictation(let transcriber): transcriber
            }
        }
    }

    private(set) var status: SpeechModelStatus = .unknown
    private(set) var localeIdentifier: String?

    var modelName: String? {
        switch kind {
        case .speech: "SpeechTranscriber"
        case .dictation: "DictationTranscriber"
        case nil: nil
        }
    }

    /// Forget the chosen recogniser so the next `prepare()` picks again (after the debug switch changes).
    func reset() async {
        await cancel()
        kind = nil
        locale = nil
        format = nil
        localeIdentifier = nil
        status = .unknown
    }

    @ObservationIgnored private var kind: ModuleKind?
    @ObservationIgnored private var locale: Locale?
    @ObservationIgnored private var format: AVAudioFormat?

    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    @ObservationIgnored private var resultsTask: Task<Void, Never>?
    @ObservationIgnored private var finalized = ""
    @ObservationIgnored private var volatile = ""
    @ObservationIgnored private var onPartial: ((String) -> Void)?
    @ObservationIgnored private var onFinal: ((String) -> Void)?

    // MARK: Setup

    func prepare() async {
        if case .downloading = status { return }
        if kind == nil {
            await resolveLocale()
        }
        guard kind != nil else {
            status = .unsupported
            return
        }
        let modules = [makeModule().module]
        switch await AssetInventory.status(forModules: modules) {
        case .installed:
            format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules)
            status = format == nil ? .unsupported : .ready
        case .supported:
            status = .needsDownload
        case .downloading:
            status = .downloading(0)
        case .unsupported:
            status = .unsupported
        @unknown default:
            status = .unsupported
        }
    }

    func downloadModel() async throws {
        if kind == nil { await prepare() }
        guard kind != nil else { throw SpeechEngineError.unsupported }
        let modules = [makeModule().module]
        if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            status = .downloading(0)
            let progress = request.progress
            let watcher = Task { [weak self] in
                while !Task.isCancelled {
                    self?.status = .downloading(progress.fractionCompleted)
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
            defer { watcher.cancel() }
            do {
                try await request.downloadAndInstall()
            } catch {
                watcher.cancel()
                status = .needsDownload
                throw error
            }
        }
        status = .unknown
        await prepare()
    }

    private func resolveLocale() async {
        // The Mac's own language first (en-IN, say), US English only as a last resort.
        let candidates = [Locale.current, Locale(identifier: "en-US")]
        let order: [ModuleKind] = switch AppSettings.shared.speechModelChoice {
        case .automatic: [.dictation, .speech]
        case .dictationTranscriber: [.dictation]
        case .speechTranscriber: [.speech]
        }
        for kind in order {
            for candidate in candidates {
                if let match = await supportedLocale(for: kind, equivalentTo: candidate) {
                    set(kind: kind, locale: match)
                    return
                }
            }
        }
    }

    private func supportedLocale(for kind: ModuleKind, equivalentTo candidate: Locale) async -> Locale? {
        switch kind {
        case .dictation:
            return await DictationTranscriber.supportedLocale(equivalentTo: candidate)
        case .speech:
            guard SpeechTranscriber.isAvailable else { return nil }
            return await SpeechTranscriber.supportedLocale(equivalentTo: candidate)
        }
    }

    private func set(kind: ModuleKind, locale: Locale) {
        self.kind = kind
        self.locale = locale
        localeIdentifier = locale.identifier
    }

    private func makeModule() -> Module {
        let locale = locale ?? Locale(identifier: "en-US")
        switch kind {
        case .dictation:
            return .dictation(DictationTranscriber(locale: locale, preset: .progressiveLongDictation))
        default:
            return .speech(SpeechTranscriber(
                locale: locale,
                transcriptionOptions: [],
                reportingOptions: [.volatileResults, .fastResults],
                attributeOptions: []
            ))
        }
    }

    // MARK: Session

    func start(
        contextualStrings: [String],
        onPartial: @escaping (String) -> Void,
        onFinal: @escaping (String) -> Void
    ) async throws -> SpeechSessionInput {
        if status != .ready { await prepare() }
        guard status == .ready, let format else {
            throw status == .unsupported ? SpeechEngineError.unsupported : SpeechEngineError.notReady
        }
        await cancel()

        let module = makeModule()
        let analyzer = SpeechAnalyzer(
            modules: [module.module],
            options: .init(priority: .userInitiated, modelRetention: .lingering)
        )
        if !contextualStrings.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = contextualStrings
            try? await analyzer.setContext(context)
        }

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        finalized = ""
        volatile = ""
        self.onPartial = onPartial
        self.onFinal = onFinal
        self.analyzer = analyzer
        self.continuation = continuation

        resultsTask = Task { [weak self] in
            do {
                switch module {
                case .speech(let transcriber):
                    for try await result in transcriber.results {
                        self?.handle(text: String(result.text.characters), isFinal: result.isFinal)
                    }
                case .dictation(let transcriber):
                    for try await result in transcriber.results {
                        self?.handle(text: String(result.text.characters), isFinal: result.isFinal)
                    }
                }
            } catch {
                // The stream ends with an error when the analyzer is cancelled.
            }
        }

        do {
            try await analyzer.start(inputSequence: stream)
        } catch {
            await cancel()
            throw error
        }

        return SpeechSessionInput(format: format) { buffer in
            continuation.yield(AnalyzerInput(buffer: buffer))
        }
    }

    func finish() async throws -> String {
        guard let analyzer else { return "" }
        continuation?.finish()
        defer { clearSession() }
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        // Anything the analyzer never marked final still belongs to the dictation.
        if volatile.contains(where: { !$0.isWhitespace }) {
            onFinal?(volatile)
        }
        return (finalized + volatile).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() async {
        guard let analyzer else { return }
        continuation?.finish()
        resultsTask?.cancel()
        clearSession()
        await analyzer.cancelAndFinishNow()
    }

    private func clearSession() {
        analyzer = nil
        continuation = nil
        resultsTask = nil
        onPartial = nil
        onFinal = nil
    }

    private func handle(text: String, isFinal: Bool) {
        if isFinal {
            finalized = Self.joined(finalized, text)
            volatile = ""
            onFinal?(text)
        } else {
            volatile = text
        }
        onPartial?(Self.joined(finalized, volatile))
    }

    /// Segments don't always carry their own space: never let "gmail.com." run into the next word.
    private static func joined(_ head: String, _ tail: String) -> String {
        guard let last = head.last, let first = tail.first, !last.isWhitespace, !first.isWhitespace else {
            return head + tail
        }
        return head + " " + tail
    }
}
