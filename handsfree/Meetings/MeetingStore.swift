import Foundation
import Observation
import SwiftData

struct ActionItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var text: String
    var owner: String?
    var done = false
}

enum SummaryState: String, Codable {
    case pending
    case done
    /// Apple Intelligence is off or unsupported: the transcript is saved without a summary.
    case unavailable
    case failed
}

/// A saved meeting. Audio is never stored, only text.
@Model
final class Meeting {
    @Attribute(.unique) var id: UUID
    var title: String
    var date: Date
    var duration: TimeInterval
    var notes: String
    var fromCalendar: Bool
    var capturedOthers: Bool
    var lines: [TranscriptLine]
    var summary: [String]
    var decisions: [String]
    var actionItems: [ActionItem]
    var summaryStateRaw: String
    /// Short pastel label, like "Standup" or "1:1".
    var tag: String
    var isRecording: Bool

    init(title: String, date: Date, fromCalendar: Bool, capturedOthers: Bool) {
        id = UUID()
        self.title = title
        self.date = date
        duration = 0
        notes = ""
        self.fromCalendar = fromCalendar
        self.capturedOthers = capturedOthers
        lines = []
        summary = []
        decisions = []
        actionItems = []
        summaryStateRaw = SummaryState.pending.rawValue
        tag = ""
        isRecording = true
    }

    var summaryState: SummaryState {
        get { SummaryState(rawValue: summaryStateRaw) ?? .pending }
        set { summaryStateRaw = newValue.rawValue }
    }
}

/// Saves meetings with SwiftData: a draft while recording (autosaved), the full record on stop,
/// then the summary once the model has made it.
@Observable
final class MeetingStore {
    static let shared = MeetingStore()

    let container: ModelContainer?
    private(set) var loadError: String?

    @ObservationIgnored private var draft: Meeting?
    @ObservationIgnored private var autosaveTask: Task<Void, Never>?
    private static let autosaveInterval: Duration = .seconds(10)

    var context: ModelContext? { container?.mainContext }

    init() {
        do {
            container = try ModelContainer(for: Meeting.self)
        } catch {
            container = nil
            loadError = error.localizedDescription
        }
        markInterruptedRecordings()
    }

    // MARK: Recording

    /// Called when recording starts: creates the draft and keeps it saved every few seconds.
    func recordingStarted(_ recorder: MeetingRecorder) {
        guard let context else { return }
        let meeting = Meeting(
            title: recorder.title,
            date: recorder.startedAt ?? Date(),
            fromCalendar: recorder.fromCalendar,
            capturedOthers: recorder.capturesOthers
        )
        context.insert(meeting)
        try? context.save()
        draft = meeting

        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.autosaveInterval)
                self?.copyLive(from: recorder)
            }
        }
    }

    /// Stop from the pill, the menu bar or the floating pill.
    func stopAndSave() async {
        let recorder = MeetingRecorder.shared
        guard let result = await recorder.stop() else { return }
        autosaveTask?.cancel()
        autosaveTask = nil
        guard let meeting = draft else { return }
        draft = nil

        copyLive(from: recorder)
        meeting.lines = result.lines
        meeting.duration = result.duration
        meeting.isRecording = false
        meeting.summaryState = .pending
        try? context?.save()

        MainWindow.shared.showMeeting(meeting.id)
        await MeetingSummarizer.summarize(meeting)
        try? context?.save()
    }

    func delete(_ meeting: Meeting) {
        context?.delete(meeting)
        try? context?.save()
    }

    func meeting(id: UUID) -> Meeting? {
        let descriptor = FetchDescriptor<Meeting>(predicate: #Predicate { $0.id == id })
        return try? context?.fetch(descriptor).first
    }

    private func copyLive(from recorder: MeetingRecorder) {
        guard let meeting = draft else { return }
        meeting.title = recorder.title.isEmpty ? meeting.title : recorder.title
        meeting.notes = recorder.notes
        meeting.lines = recorder.lines
        meeting.duration = recorder.elapsed()
        try? context?.save()
    }

    /// A draft still marked recording at launch means the app quit mid-meeting. Keep what was saved.
    private func markInterruptedRecordings() {
        guard let context else { return }
        let descriptor = FetchDescriptor<Meeting>(predicate: #Predicate { $0.isRecording })
        for meeting in (try? context.fetch(descriptor)) ?? [] {
            meeting.isRecording = false
            meeting.summaryState = .failed
        }
        try? context.save()
    }
}
