import AppKit
import Foundation
import Observation

/// Owns the dictation state machine and tells each module when to start, stop or cancel.
///
/// Only Idle accepts a double-tap, only Listening accepts the stop tap, and Esc cancels
/// from Listening or Processing.
@Observable
final class DictationController {
    static let shared = DictationController()

    enum State {
        case idle
        case listening
        case processing
    }

    private(set) var state: State = .idle
    private(set) var lastDictation: LastDictation?

    /// Settings' "try it" box: while armed, the next double-tap is reported instead of dictating.
    var gestureTestArmed = false
    private(set) var gestureTestDetectedAt: Date?

    let speech = AppleSpeechEngine()
    let cleaner = FoundationModelsCleaner()

    @ObservationIgnored private let settings = AppSettings.shared
    @ObservationIgnored private let permissions = Permissions.shared
    @ObservationIgnored private let hud = HUDController()
    @ObservationIgnored private let hotkey = HotkeyMonitor()
    @ObservationIgnored private let audio = AudioCapture()
    @ObservationIgnored private let inserter = TextInserter()

    @ObservationIgnored private var sessionID = 0
    @ObservationIgnored private var startedAt = Date.distantPast
    @ObservationIgnored private var cooldownUntil: TimeInterval = 0
    @ObservationIgnored private var startTask: Task<Bool, Never>?
    @ObservationIgnored private var pipelineTask: Task<Void, Never>?
    @ObservationIgnored private var maxDurationTask: Task<Void, Never>?

    /// A stop tap this soon after starting is the tail of the double-tap, not a real stop.
    private static let minimumListening: TimeInterval = 0.4
    private static let cooldown: TimeInterval = 0.3
    /// Above this, cleanup would outgrow the on-device model's context window.
    private static let maxWordsForModel = 350

    private init() {}

    func bootstrap() {
        hotkey.onEvent = { [weak self] event in
            self?.handle(event)
        }
        hotkey.shouldSwallowEscape = { [weak self] in
            self?.state != .idle && self != nil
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
            if state != .idle {
                cancel()
            }
        }
    }

    func toggle() {
        switch state {
        case .idle: start()
        case .listening: stop()
        case .processing: break
        }
    }

    // MARK: Start

    func start() {
        guard state == .idle, ProcessInfo.processInfo.systemUptime >= cooldownUntil else { return }

        guard permissions.microphone else {
            hud.showError("Microphone access is needed", action: .openMicrophone)
            return
        }
        switch speech.status {
        case .ready, .unknown:
            break
        case .needsDownload:
            // Fetch it now so the next double-tap works, and say why this one didn't.
            Task { try? await speech.downloadModel() }
            hud.showError("Downloading the speech model. Try again shortly", action: .openSetup)
            return
        case .downloading:
            hud.showError("Still downloading the speech model", action: .openSetup)
            return
        case .unsupported:
            hud.showError("Speech recognition isn't available for your language")
            return
        }

        sessionID += 1
        let id = sessionID
        state = .listening
        startedAt = Date()
        playSound("Tink")
        hud.showListening(triggerSymbol: settings.triggerKey.symbol)

        if settings.cleanupMode == .smart {
            cleaner.prewarm(tone: ContextProvider.current().tone)
        }

        let hints = settings.dictionary.map(\.replacement).filter { !$0.isEmpty }
        startTask = Task { [weak self] in
            guard let self else { return false }
            do {
                let input = try await self.speech.start(contextualStrings: hints) { [weak self] text in
                    self?.hud.model.transcript = text
                }
                guard id == self.sessionID else {
                    await self.speech.cancel()
                    return false
                }
                try self.audio.start(targetFormat: input.format, onBuffer: input.feed) { [hud = self.hud] level in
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

            let context = ContextProvider.current()
            let text = await self.cleanUp(raw, context: context)
            guard id == self.sessionID else { return }

            let result = await self.inserter.insert(text)
            switch result {
            case .inserted:
                self.lastDictation = LastDictation(text: text, appName: context.appName, date: Date(), inserted: true)
                self.hud.showInserted()
            case .copiedOnly(let reason):
                self.lastDictation = LastDictation(text: text, appName: context.appName, date: Date(), inserted: false)
                self.hud.showError(
                    "Copied to clipboard. Paste with ⌘V",
                    action: reason == .noAccessibility ? .fixAccessibility : nil
                )
            }
            self.finishSession()
        }
    }

    /// Rule-based pass and dictionary first, then the model with the front app's tone.
    private func cleanUp(_ raw: String, context: AppContext) async -> String {
        switch settings.cleanupMode {
        case .raw:
            return raw
        case .light:
            return RuleBasedCleaner.clean(raw, dictionary: settings.dictionary)
        case .smart:
            let base = RuleBasedCleaner.clean(raw, dictionary: settings.dictionary)
            let words = RuleBasedCleaner.wordCount(base)
            guard context.tone != .verbatim, cleaner.isAvailable, (4...Self.maxWordsForModel).contains(words) else {
                return base
            }
            let timeout = Self.cleanupTimeout(words: words)
            guard let cleaned = await cleaner.clean(base, tone: context.tone, timeout: timeout) else {
                return base
            }
            return RuleBasedCleaner.applyDictionary(settings.dictionary, to: cleaned)
        }
    }

    /// 1.5 s for a sentence, growing with length because the model writes the text back out.
    static func cleanupTimeout(words: Int) -> TimeInterval {
        min(1.5 + Double(words) * 0.04, 6)
    }

    // MARK: Cancel and finish

    func cancel() {
        guard state != .idle else { return }
        sessionID += 1
        maxDurationTask?.cancel()
        pipelineTask?.cancel()
        audio.stop()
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
