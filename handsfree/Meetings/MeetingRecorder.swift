import AppKit
import Foundation
import Observation

enum Speaker: String, Codable {
    case me = "Me"
    case others = "Others"
}

/// One finished line of a meeting transcript.
struct TranscriptLine: Codable, Identifiable, Equatable {
    var id = UUID()
    var speaker: Speaker
    /// Seconds from the start of the meeting.
    var start: TimeInterval
    var text: String
}

/// Runs a note-taking session: mic (Me) and system audio (Others), each with its own
/// transcriber. Owns the live state the meeting screen shows. Audio is never kept.
@Observable
final class MeetingRecorder {
    static let shared = MeetingRecorder()

    enum Phase: Equatable {
        case idle
        /// Waiting for the user to allow system audio. `asked` once the system prompt was shown.
        case needsSystemAudio(asked: Bool)
        case starting
        case recording
        case finishing
    }

    private(set) var phase: Phase = .idle
    private(set) var startedAt: Date?
    private(set) var lines: [TranscriptLine] = []
    /// Words still being recognised, per speaker.
    private(set) var pending: [Speaker: String] = [:]
    /// 0–1, the louder of the two sources, for the waveform.
    private(set) var level: Float = 0
    private(set) var capturesOthers = false
    private(set) var errorMessage: String?

    var title = ""
    var notes = ""
    var fromCalendar = false

    var isActive: Bool { phase != .idle }
    var isRecording: Bool { phase == .recording }
    private(set) var isPaused = false
    @ObservationIgnored private var pausedTotal: TimeInterval = 0
    @ObservationIgnored private var pausedAt: Date?
    /// Drops audio while paused. Read on the audio threads.
    @ObservationIgnored private let gate = AudioGate()

    /// Recording time so far, not counting pauses.
    func elapsed(at date: Date = Date()) -> TimeInterval {
        guard let startedAt else { return 0 }
        let pausedNow = pausedAt.map { date.timeIntervalSince($0) } ?? 0
        return max(0, date.timeIntervalSince(startedAt) - pausedTotal - pausedNow)
    }

    func togglePause() {
        guard phase == .recording else { return }
        if let pausedAt {
            pausedTotal += Date().timeIntervalSince(pausedAt)
            self.pausedAt = nil
            isPaused = false
            gate.isOpen = true
        } else {
            pausedAt = Date()
            isPaused = true
            gate.isOpen = false
            level = 0
        }
    }

    @ObservationIgnored private let mic = AudioCapture()
    @ObservationIgnored private let system = SystemAudioCapture()
    @ObservationIgnored private var meTranscriber: MeetingTranscriber?
    @ObservationIgnored private var othersTranscriber: MeetingTranscriber?
    @ObservationIgnored private var levels: [Speaker: Float] = [:]

    // MARK: Start

    /// Opens the meeting screen and starts, or asks for system audio first.
    func begin(title: String? = nil, fromCalendar: Bool = false) {
        MainWindow.shared.showLiveMeeting()
        guard phase == .idle else { return }
        reset()
        let eventTitle = title == nil ? CalendarWatcher.shared.currentEventTitle() : nil
        self.title = title ?? eventTitle ?? Self.defaultTitle()
        self.fromCalendar = fromCalendar || eventTitle != nil
        if SystemAudioCapture.isAllowed {
            Task { await startRecording(withOthers: true) }
        } else {
            phase = .needsSystemAudio(asked: false)
        }
    }

    /// "Turn on" in the setup card.
    func turnOnSystemAudio() {
        if SystemAudioCapture.requestAccess() {
            Task { await startRecording(withOthers: true) }
        } else {
            // Granting in System Settings only takes effect after a relaunch.
            phase = .needsSystemAudio(asked: true)
            Permissions.shared.openSystemSettings(anchor: "Privacy_ScreenCapture")
        }
    }

    func recordMicOnly() {
        Task { await startRecording(withOthers: false) }
    }

    func cancelSetup() {
        phase = .idle
    }

    /// macOS applies the screen-recording permission only to a fresh launch.
    func reopenApp() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    private func startRecording(withOthers: Bool) async {
        phase = .starting
        errorMessage = nil
        if SessionController.shared.state != .idle {
            SessionController.shared.cancel()
        }
        do {
            guard let locale = await MeetingTranscriber.locale() else { throw SpeechEngineError.unsupported }
            try await MeetingTranscriber.installAssets(locale: locale)
            let hints = AppSettings.shared.dictionary.map(\.replacement).filter { !$0.isEmpty }

            let me = MeetingTranscriber()
            let meInput = try await me.start(locale: locale, hints: hints) { [weak self] result in
                Task { @MainActor in self?.receive(result, from: .me) }
            }
            meTranscriber = me
            let gate = gate
            gate.isOpen = true
            let feedMe = meInput.feed
            try mic.start(targetFormat: meInput.format, onBuffer: { if gate.isOpen { feedMe($0) } }) { [weak self] level in
                Task { @MainActor in self?.setLevel(level, for: .me) }
            }

            if withOthers {
                let others = MeetingTranscriber()
                let othersInput = try await others.start(locale: locale, hints: hints) { [weak self] result in
                    Task { @MainActor in self?.receive(result, from: .others) }
                }
                othersTranscriber = others
                let feedOthers = othersInput.feed
                try await system.start(
                    targetFormat: othersInput.format,
                    onBuffer: { if gate.isOpen { feedOthers($0) } }
                ) { [weak self] level in
                    Task { @MainActor in self?.setLevel(level, for: .others) }
                }
            }
            capturesOthers = withOthers
            startedAt = Date()
            phase = .recording
            MeetingStore.shared.recordingStarted(self)
        } catch {
            errorMessage = error.localizedDescription
            await tearDown()
            phase = .idle
        }
    }

    // MARK: Stop

    /// Stops capture, waits for the last words, and returns the finished transcript.
    func stop() async -> (lines: [TranscriptLine], duration: TimeInterval)? {
        guard phase == .recording, let startedAt else { return nil }
        phase = .finishing
        mic.stop()
        await system.stop()
        await meTranscriber?.finish()
        await othersTranscriber?.finish()
        flushPending()
        _ = startedAt
        let result = (lines, elapsed())
        meTranscriber = nil
        othersTranscriber = nil
        level = 0
        phase = .idle
        return result
    }

    private func tearDown() async {
        mic.stop()
        await system.stop()
        await meTranscriber?.cancel()
        await othersTranscriber?.cancel()
        meTranscriber = nil
        othersTranscriber = nil
    }

    // MARK: Results

    private func receive(_ result: MeetingTranscriber.Result, from speaker: Speaker) {
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.isFinal else {
            pending[speaker] = text
            return
        }
        pending[speaker] = nil
        guard !text.isEmpty else { return }
        let line = TranscriptLine(speaker: speaker, start: result.start, text: text)
        // Two streams finish out of step; keep the transcript in time order.
        let index = lines.lastIndex { $0.start <= line.start }.map { $0 + 1 } ?? 0
        lines.insert(line, at: index)
    }

    private func flushPending() {
        for (speaker, text) in pending where !text.isEmpty {
            let start = Date().timeIntervalSince(startedAt ?? Date())
            lines.append(TranscriptLine(speaker: speaker, start: start, text: text))
        }
        pending = [:]
    }

    private func setLevel(_ value: Float, for speaker: Speaker) {
        guard !isPaused else { return }
        levels[speaker] = value
        let loudest = levels.values.max() ?? 0
        level = level * 0.6 + loudest * 0.4
    }

    private func reset() {
        lines = []
        pending = [:]
        notes = ""
        level = 0
        startedAt = nil
        pausedAt = nil
        pausedTotal = 0
        isPaused = false
        errorMessage = nil
        capturesOthers = false
    }

    private static func defaultTitle() -> String {
        "Meeting, " + Date().formatted(date: .abbreviated, time: .shortened)
    }
}

/// An on/off switch the audio threads can read safely.
nonisolated final class AudioGate: @unchecked Sendable {
    private let lock = NSLock()
    private var open = true

    var isOpen: Bool {
        get { lock.withLock { open } }
        set { lock.withLock { open = newValue } }
    }
}
