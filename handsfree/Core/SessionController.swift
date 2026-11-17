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
    /// What happened in the last dictation, for the debug view. Never contains transcript text.
    private(set) var lastLog: DictationLog?
    @ObservationIgnored private var lastPreview = ""
    /// Set while the model is tidying: ends the wait and pastes the rule-cleaned text.
    @ObservationIgnored private var pasteNow: (() -> Void)?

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

    // Cleanup for the running dictation. The model is prewarmed while the user talks.
    @ObservationIgnored private var cleaner: FoundationModelsCleaner?
    @ObservationIgnored private var cleanupConfig = TextCleanup.Config()
    @ObservationIgnored private var context = AppContext(appName: nil, bundleID: nil, mode: .standard)

    /// Words the recogniser tends to miss for Indian English and work talk. The user's
    /// Dictionary words are added to these.
    private static let builtInHints = [
        "lakh", "crore", "rupees", "standup", "API", "Slack", "Zoom", "needful", "hai", "kal",
    ]

    /// A stop tap this soon after starting is the tail of the double-tap, not a real stop.
    private static let minimumListening: TimeInterval = 0.4
    private static let cooldown: TimeInterval = 0.3
    private init() {}

    func bootstrap() {
        hotkey.onEvent = { [weak self] event in
            self?.handle(event)
        }
        hotkey.shouldSwallowEscape = { [weak self] in
            guard let self else { return false }
            return self.state != .idle
        }
        hotkey.shouldHandlePasteLast = { [weak self] in
            guard let self else { return false }
            return self.state == .idle && self.hasLastDictation
        }
        hotkey.start()
        hud.model.onAction = { [weak self] action in
            self?.perform(action)
        }
        hud.model.onCancel = { [weak self] in self?.cancel() }
        hud.model.onDone = { [weak self] in self?.stop() }
        hud.model.onPasteNow = { [weak self] in self?.pasteNow?() }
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
        case .pasteLast:
            pasteLastDictation()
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
        hud.showListening(showsWords: settings.showLiveWords)

        prepareCleanup()
        let hints = Self.builtInHints + settings.dictionary.map(\.replacement).filter { !$0.isEmpty }
        let hud = hud
        startTask = Task { [weak self] in
            guard let self else { return false }
            do {
                let input = try await self.speech.start(
                    contextualStrings: hints,
                    onPartial: { [weak self] in
                        hud.model.transcript = $0
                        self?.lastPreview = $0
                    },
                    onFinal: { _ in }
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
        guard !MeetingRecorder.shared.isActive else {
            hud.showNotice("The note taker is using the mic")
            return false
        }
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

    /// Reads the app in front and warms up the model, so cleanup is ready by the stop tap.
    private func prepareCleanup() {
        let context = ContextProvider.current()
        self.context = context
        let mode = settings.cleanupMode

        cleaner = nil
        if mode == .smart, context.mode != .code, FoundationModelsCleaner.isAvailable {
            let model = FoundationModelsCleaner(tone: Tone(context: context.mode))
            Task { await model.prewarm() }
            cleaner = model
        }
        cleanupConfig = TextCleanup.Config(
            mode: mode,
            context: context.mode,
            allowlist: settings.repeatAllowlist,
            dictionary: settings.dictionary.map { Replacement(heard: $0.heard, replacement: $0.replacement) }
        )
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

            let text = await self.cleanUp(raw, stoppedAt: stoppedAt)
            guard id == self.sessionID, !Task.isCancelled else { return }
            guard !text.isEmpty else {
                self.hud.showNotice("Nothing to insert")
                self.finishSession()
                return
            }
            await self.insert(text)
            self.finishSession()
        }
    }

    /// Rules, then one model pass over the whole text. Records what happened for the debug log.
    private func cleanUp(_ raw: String, stoppedAt: ContinuousClock.Instant) async -> String {
        hud.showProcessing(words: raw.split(whereSeparator: \.isWhitespace).count)
        let full = await cleanOrPasteNow(raw)
        let pastedEarly = full == nil
        let text: String
        let finalReport: CleanupReport
        if let full {
            (text, finalReport) = full
        } else {
            // "Paste now": the rules alone, which take no time.
            var rulesOnly = cleanupConfig
            rulesOnly.mode = cleanupConfig.mode == .raw ? .raw : .light
            (text, finalReport) = await TextCleanup.clean(raw, config: rulesOnly, ai: nil)
        }

        let elapsed = ContinuousClock.now - stoppedAt
        var entry = DictationLog(
            date: Date(),
            locale: speech.localeIdentifier ?? "unknown",
            speechModel: speech.modelName ?? "unknown",
            cleanupMode: cleanupConfig.mode.rawValue,
            contextMode: context.mode.rawValue,
            words: finalReport.words,
            reasons: finalReport.reasons,
            aiOutcome: pastedEarly ? "skipped (paste now)" : finalReport.summary,
            stopToReadyMilliseconds: Int(elapsed / .milliseconds(1))
        )
        #if DEBUG
        entry.texts = DictationLog.Texts(preview: lastPreview, raw: raw, cleaned: text)
        #endif
        lastPreview = ""
        lastLog = entry
        // Settings and timings only. Transcript text is never logged.
        log.notice("\(entry.oneLine, privacy: .public)")
        return text
    }

    /// Runs the full cleanup, unless "Paste now" is clicked first. Nil means it was.
    private func cleanOrPasteNow(_ raw: String) async -> (text: String, report: CleanupReport)? {
        let config = cleanupConfig
        let cleaner = cleaner
        let full = Task { await TextCleanup.clean(raw, config: config, ai: cleaner) }
        let race = PasteRace()
        let result: (text: String, report: CleanupReport)? = await withCheckedContinuation { continuation in
            pasteNow = {
                guard race.claim() else { return }
                full.cancel()
                continuation.resume(returning: nil)
            }
            Task {
                let value = await full.value
                guard race.claim() else { return }
                continuation.resume(returning: value)
            }
        }
        pasteNow = nil
        return result
    }

    private func insert(_ text: String) async {
        state = .inserting
        let appName = ContextProvider.current().appName
        HistoryStore.shared.add(text, appName: appName)
        switch await inserter.insert(text) {
        case .inserted:
            lastDictation = LastDictation(text: text, appName: appName, date: Date(), inserted: true)
            hud.showInserted()
        case .copiedOnly(let reason):
            lastDictation = LastDictation(text: text, appName: appName, date: Date(), inserted: false)
            hud.showCopied(action: reason == .noAccessibility ? .fixAccessibility : nil)
        }
    }

    // MARK: Cancel and finish

    func cancel() {
        guard state == .listening || state == .processing else { return }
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
        cleaner = nil
        hotkey.resetGesture()
        cooldownUntil = ProcessInfo.processInfo.systemUptime + Self.cooldown
    }

    // MARK: Helpers

    /// Pastes the last dictation again where the cursor is (⌃⌘V or the menu).
    func pasteLastDictation() {
        guard state == .idle, let text = lastDictation?.text ?? HistoryStore.shared.entries.first?.text else { return }
        Task {
            if case .copiedOnly(let reason) = await inserter.insert(text) {
                hud.showCopied(action: reason == .noAccessibility ? .fixAccessibility : nil)
            }
        }
    }

    var hasLastDictation: Bool {
        lastDictation != nil || !HistoryStore.shared.entries.isEmpty
    }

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

/// Whichever of "cleanup finished" and "Paste now" comes first wins.
private final class PasteRace {
    private var claimed = false

    func claim() -> Bool {
        guard !claimed else { return false }
        claimed = true
        return true
    }
}
