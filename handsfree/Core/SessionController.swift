import AppKit
import CleanupAI
import CleanupKit
import Foundation
import Observation
import os

/// Owns the dictation state machine and is the only thing that starts or stops other modules.
///
/// Only Idle accepts a double-tap, only Listening accepts the stop tap, and Esc cancels
/// from Listening or Processing. Lives on the main actor because it drives the UI.
@Observable
final class SessionController {
    static let shared = SessionController()

    enum State {
        case idle
        case listening
        case processing
        case inserting
    }

    private(set) var state: State = .idle
    private(set) var lastDictation: LastDictation?

    /// Settings' "try it" box: while armed, the next double-tap is reported instead of dictating.
    var gestureTestArmed = false
    private(set) var gestureTestDetectedAt: Date?

    let speech = AppleSpeechEngine()

    @ObservationIgnored private let settings = AppSettings.shared
    @ObservationIgnored private let permissions = Permissions.shared
    @ObservationIgnored private let hud = HUDController()
    @ObservationIgnored private let hotkey = HotkeyMonitor()
    @ObservationIgnored private let audio = AudioCapture()
    @ObservationIgnored private let inserter = TextInserter()
    @ObservationIgnored private let log = Logger(subsystem: "com.divya.handsfree", category: "session")

    @ObservationIgnored private var sessionID = 0
    @ObservationIgnored private var startedAt = Date.distantPast
    @ObservationIgnored private var cooldownUntil: TimeInterval = 0
    @ObservationIgnored private var startTask: Task<Bool, Never>?
    @ObservationIgnored private var pipelineTask: Task<Void, Never>?
    @ObservationIgnored private var maxDurationTask: Task<Void, Never>?

    // Cleanup for the running dictation: phrases are cleaned while the user is still talking.
    @ObservationIgnored private var queue: SentenceQueue?
    @ObservationIgnored private var phrases: AsyncStream<String>.Continuation?
    @ObservationIgnored private var feeder: Task<Void, Never>?
    @ObservationIgnored private var context = AppContext(appName: nil, bundleID: nil, mode: .standard)

    /// A stop tap this soon after starting is the tail of the double-tap, not a real stop.
    private static let minimumListening: TimeInterval = 0.4
    private static let cooldown: TimeInterval = 0.3
    /// Longest the stop tap waits for transcription and cleanup still in flight.
    private static let stopBudget: Duration = .milliseconds(1500)

    private init() {}

    func bootstrap() {
        hotkey.onEvent = { [weak self] event in
            self?.handle(event)
        }
        hotkey.shouldSwallowEscape = { [weak self] in
            guard let self else { return false }
            return self.state != .idle
        }
        hotkey.start()
        hud.model.onAction = { [weak self] action in
            self?.perform(action)
        }
        Task {
            await speech.prepare()
            // Fetch the speech model in the background so the first double-tap just works.
            if speech.status == .needsDownload {
                try? await speech.downloadModel()
            }
        }
    }

    // MARK: Gestures

    private func handle(_ event: HotkeyMonitor.Event) {
        switch event {
        case .doubleTap:
            if gestureTestArmed {
                gestureTestArmed = false
                gestureTestDetectedAt = Date()
            } else if state == .idle {
                start()
            }
        case .tap:
            if state == .listening, Date().timeIntervalSince(startedAt) >= Self.minimumListening {
                stop()
            }
        case .escape:
            if state == .listening || state == .processing {
                cancel()
            }
        }
    }

    func toggle() {
        switch state {
        case .idle: start()
        case .listening: stop()
        case .processing, .inserting: break
        }
    }

    // MARK: Start

    func start() {
        guard state == .idle, ProcessInfo.processInfo.systemUptime >= cooldownUntil else { return }
        guard checkReady() else { return }

        sessionID += 1
        let id = sessionID
        state = .listening
        startedAt = Date()
        playSound("Tink")
        hud.showListening(triggerSymbol: settings.triggerKey.symbol)

        let phrases = startCleanup()
        let hints = settings.dictionary.map(\.replacement).filter { !$0.isEmpty }
        let hud = hud
        startTask = Task { [weak self] in
            guard let self else { return false }
            do {
                let input = try await self.speech.start(
                    contextualStrings: hints,
                    onPartial: { hud.model.transcript = $0 },
                    onFinal: { phrases.yield($0) }
                )
                guard id == self.sessionID else {
                    await self.speech.cancel()
                    return false
                }
                try self.audio.start(targetFormat: input.format, onBuffer: input.feed) { level in
                    Task { @MainActor in hud.pushLevel(level) }
                }
                return true
            } catch {
                if id == self.sessionID {
                    await self.speech.cancel()
                    self.fail(error.localizedDescription)
                }
                return false
            }
        }

        let limit = Double(settings.maxDurationMinutes) * 60
        maxDurationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(limit))
            guard !Task.isCancelled, let self, id == self.sessionID else { return }
            self.stop()
        }
    }

    private func checkReady() -> Bool {
        guard permissions.microphone else {
            hud.showError("Microphone access is needed", action: .openMicrophone)
            return false
        }
        switch speech.status {
        case .ready, .unknown:
            return true
        case .needsDownload:
            // Fetch it now so the next double-tap works, and say why this one didn't.
            Task { try? await speech.downloadModel() }
            hud.showError("Downloading the speech model. Try again shortly", action: .openSetup)
        case .downloading:
            hud.showError("Still downloading the speech model", action: .openSetup)
        case .unsupported:
            hud.showError("Speech recognition isn't available for your language")
        }
        return false
    }

    /// Sets up the sentence queue for this dictation and returns where final phrases go.
    private func startCleanup() -> AsyncStream<String>.Continuation {
        let context = ContextProvider.current()
        self.context = context
        let mode = settings.cleanupMode

        var cleaner: FoundationModelsCleaner?
        if mode == .smart, context.mode != .code, FoundationModelsCleaner.isAvailable {
            let model = FoundationModelsCleaner(tone: Tone(context: context.mode))
            Task { await model.prewarm() }
            cleaner = model
        }
        let config = SentenceQueue.Config(
            mode: mode,
            context: context.mode,
            allowlist: settings.repeatAllowlist,
            dictionary: settings.dictionary.map { Replacement(heard: $0.heard, replacement: $0.replacement) }
        )
        let queue = SentenceQueue(config: config, ai: cleaner)
        self.queue = queue

        // One consumer keeps the phrases in the order the engine produced them.
        let (stream, continuation) = AsyncStream<String>.makeStream()
        feeder = Task {
            for await phrase in stream {
                await queue.enqueue(phrase)
            }
        }
        phrases = continuation
        return continuation
    }

    // MARK: Stop

    func stop() {
        guard state == .listening else { return }
        state = .processing
        maxDurationTask?.cancel()
        hotkey.resetGesture()
        playSound("Pop")
        hud.showProcessing()

        let id = sessionID
        let pendingStart = startTask
        let stoppedAt = ContinuousClock.now
        pipelineTask = Task { [weak self] in
            guard let self else { return }
            // If the stop tap beat the engine's start-up, let that finish first.
            guard await pendingStart?.value == true, id == self.sessionID else { return }
            self.audio.stop()

            let raw: String
            do {
                raw = try await self.speech.finish()
            } catch {
                if id == self.sessionID { self.fail("Couldn't transcribe that") }
                return
            }
            guard id == self.sessionID else { return }
            guard !raw.isEmpty else {
                self.hud.showNotice("Didn't catch anything")
                self.finishSession()
                return
            }

            let text = await self.finishCleanup(stoppedAt: stoppedAt)
            guard id == self.sessionID else { return }
            guard !text.isEmpty else {
                self.hud.showNotice("Nothing to insert")
                self.finishSession()
                return
            }
            await self.insert(text)
            self.finishSession()
        }
    }

    /// Flushes the last phrases into the queue and waits for it, within the stop budget.
    private func finishCleanup(stoppedAt: ContinuousClock.Instant) async -> String {
        phrases?.finish()
        await feeder?.value
        guard let queue else { return "" }

        let remaining = Self.stopBudget - (ContinuousClock.now - stoppedAt)
        let text = await queue.finish(maxWait: max(remaining, .milliseconds(200)))

        // Timing only. Transcript text is never logged.
        let elapsed = ContinuousClock.now - stoppedAt
        let milliseconds = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
        log.info("stop tap to text ready: \(milliseconds) ms")
        #if DEBUG
        let rejections = await queue.rejections
        if !rejections.isEmpty {
            log.debug("model results rejected: \(rejections.joined(separator: ", "))")
        }
        #endif
        return text.trimmingCharacters(in: .whitespaces)
    }

    private func insert(_ text: String) async {
        state = .inserting
        let appName = ContextProvider.current().appName
        switch await inserter.insert(text) {
        case .inserted:
            lastDictation = LastDictation(text: text, appName: appName, date: Date(), inserted: true)
            hud.showInserted()
        case .copiedOnly(let reason):
            lastDictation = LastDictation(text: text, appName: appName, date: Date(), inserted: false)
            hud.showError(
                "Copied to clipboard. Paste with ⌘V",
                action: reason == .noAccessibility ? .fixAccessibility : nil
            )
        }
    }

    // MARK: Cancel and finish

    func cancel() {
        guard state == .listening || state == .processing else { return }
        sessionID += 1
        maxDurationTask?.cancel()
        pipelineTask?.cancel()
        audio.stop()
        if let queue {
            Task { await queue.cancel() }
        }
        Task { await speech.cancel() }
        hud.hide()
        finishSession()
    }

    private func fail(_ message: String) {
        maxDurationTask?.cancel()
        audio.stop()
        hud.showError(message)
        finishSession()
    }

    private func finishSession() {
        state = .idle
        startTask = nil
        phrases?.finish()
        phrases = nil
        feeder = nil
        queue = nil
        hotkey.resetGesture()
        cooldownUntil = ProcessInfo.processInfo.systemUptime + Self.cooldown
    }

    // MARK: Helpers

    func copyLastDictation() {
        guard let lastDictation else { return }
        inserter.copy(lastDictation.text)
    }

    private func perform(_ action: HUDAction) {
        hud.hide()
        switch action {
        case .fixAccessibility:
            permissions.request(.accessibility)
        case .openMicrophone:
            permissions.request(.microphone)
        case .openSetup:
            OnboardingWindow.shared.show()
        }
    }

    private func playSound(_ name: String) {
        guard settings.soundsEnabled else { return }
        NSSound(named: name)?.play()
    }
}
