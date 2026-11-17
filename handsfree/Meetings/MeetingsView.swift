import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum MeetingRoute: Equatable {
    case list
    case live
    case detail(UUID)
}

/// The "Meeting notes" section: the list, the meeting being recorded, or one saved meeting.
struct MeetingsView: View {
    @Bindable var selection: MainSelection
    private let recorder = MeetingRecorder.shared

    var body: some View {
        switch selection.meetingRoute {
        case .live where recorder.isActive:
            MeetingRecordingView(back: { selection.meetingRoute = .list })
        case .detail(let id):
            if let meeting = MeetingStore.shared.meeting(id: id) {
                MeetingDetailView(meeting: meeting, back: { selection.meetingRoute = .list })
                    .id(id)
            } else {
                MeetingListView(selection: selection)
            }
        default:
            MeetingListView(selection: selection)
        }
    }
}

// MARK: - List

private struct MeetingListView: View {
    @Bindable var selection: MainSelection
    private let recorder = MeetingRecorder.shared
    private let calendar = CalendarWatcher.shared

    @Query(filter: #Predicate<Meeting> { !$0.isRecording }, sort: \Meeting.date, order: .reverse)
    private var meetings: [Meeting]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if recorder.isActive {
                    recordingBanner.padding(.bottom, 16)
                }
                if meetings.isEmpty {
                    Text("No meeting notes yet. Start one when a call begins. Everything stays on this Mac.")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                }
                ForEach(meetings) { meeting in
                    MeetingListRow(meeting: meeting) { selection.meetingRoute = .detail(meeting.id) }
                        .contextMenu {
                            Button("Delete", role: .destructive) { MeetingStore.shared.delete(meeting) }
                        }
                    Divider()
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: 900, alignment: .leading)
        }
        .navigationTitle("Meeting notes")
        .toolbar {
            if !calendar.isConnected {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await calendar.connect() }
                    } label: {
                        Label("Connect calendar", systemImage: "calendar")
                    }
                    .help("Optional. Names notes after your events and offers to start notes when a call begins. Stays on this Mac.")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(recorder.isActive ? "Open meeting note" : "New meeting note") {
                    recorder.begin()
                }
                .buttonStyle(.yellow)
            }
        }
    }

    private var recordingBanner: some View {
        Button {
            selection.meetingRoute = .live
        } label: {
            HStack(spacing: 8) {
                Circle().fill(Theme.recordRed).frame(width: 7, height: 7)
                Text(recorder.isRecording ? "Recording: \(recorder.title)" : "Setting up the note taker")
                    .fontWeight(.medium)
                Spacer()
                Text("Open").foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Theme.selection.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

enum MeetingFormat {
    static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    static func minutes(_ duration: TimeInterval) -> String {
        "\(max(1, Int((duration / 60).rounded()))) min"
    }

    /// "12:04" or "1:02:09".
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Detail

private struct MeetingDetailView: View {
    @Bindable var meeting: Meeting
    let back: () -> Void

    @State private var tab: Tab = .summary
    @State private var copied = false
    @State private var renaming = false
    @State private var newTitle = ""

    enum Tab: String, CaseIterable, Identifiable {
        case summary = "Summary"
        case transcript = "Transcript"

        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("View", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Group {
                switch tab {
                case .summary: SummaryContent(meeting: meeting)
                case .transcript: TranscriptContent(lines: meeting.lines)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            AskField(context: .saved(meeting))
            Text("Summary made on this Mac. Audio is not kept.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .navigationTitle(meeting.title)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(action: back) { Image(systemName: "chevron.left") }
                    .help("Meeting notes")
            }
            ToolbarItem(placement: .primaryAction) {
                Button(copied ? "Copied" : "Copy as Markdown") { copyMarkdown() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Export") { export() }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Rename…") {
                        newTitle = meeting.title
                        renaming = true
                    }
                    Divider()
                    Button("Delete", role: .destructive) {
                        MeetingStore.shared.delete(meeting)
                        back()
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuIndicator(.hidden)
            }
        }
        .inspector(isPresented: .constant(true)) {
            DetailInspector(meeting: meeting)
                .inspectorColumnWidth(260)
        }
        .alert("Rename meeting", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Rename") {
                let title = newTitle.trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { meeting.title = title }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func copyMarkdown() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(MeetingMarkdown.make(meeting), forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            copied = false
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = meeting.title.replacingOccurrences(of: "/", with: "-") + ".md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? MeetingMarkdown.make(meeting).write(to: url, atomically: true, encoding: .utf8)
    }
}

private struct SummaryContent: View {
    let meeting: Meeting

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch meeting.summaryState {
                case .pending:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Writing the summary on this Mac…")
                    }
                case .unavailable:
                    note("Apple Intelligence isn't available, so only the transcript was saved. Turn it on in System Settings → Apple Intelligence & Siri.")
                case .failed where meeting.summary.isEmpty:
                    note("The summary couldn't be made. The transcript and your notes are saved.")
                default:
                    bullets("Summary", meeting.summary)
                    if !meeting.decisions.isEmpty {
                        bullets("Decisions", meeting.decisions)
                    }
                }
                if !meeting.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("My notes").fontWeight(.semibold)
                        Text(meeting.notes).textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func bullets(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).fontWeight(.semibold)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("•")
                    Text(item).textSelection(.enabled)
                }
            }
        }
    }
}

private struct TranscriptContent: View {
    let lines: [TranscriptLine]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if lines.isEmpty {
                    Text("No words were caught in this meeting.").foregroundStyle(.secondary)
                }
                ForEach(lines) { line in
                    TranscriptLineRow(line: line, showsTime: true)
                    Divider()
                }
            }
        }
    }
}

private struct DetailInspector: View {
    @Bindable var meeting: Meeting

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 0) {
                    heading("Action items")
                    if meeting.actionItems.isEmpty {
                        Text(meeting.summaryState == .pending ? "Coming with the summary…" : "None")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    }
                    ForEach($meeting.actionItems) { $item in
                        Toggle(isOn: $item.done) {
                            Text("\(item.text)\(Text(item.owner.map { ", \($0)" } ?? "").fontWeight(.semibold))")
                                .strikethrough(item.done)
                                .foregroundStyle(item.done ? .secondary : .primary)
                        }
                        .toggleStyle(.checkbox)
                        .padding(.vertical, 6)
                        Divider()
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    heading("Details")
                    detail("Date", "\(MeetingFormat.day(meeting.date)), \(meeting.date.formatted(date: .omitted, time: .shortened))")
                    detail("Duration", MeetingFormat.minutes(meeting.duration))
                    detail("Speakers", meeting.capturedOthers ? "Me, Others" : "Me")
                    if meeting.fromCalendar {
                        detail("Source", "Calendar")
                    }
                }
            }
            .padding(16)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.bottom, 6)
    }

    private func detail(_ label: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                Text(value)
            }
            .padding(.vertical, 6)
            Divider()
        }
    }
}

enum MeetingMarkdown {
    static func make(_ meeting: Meeting) -> String {
        var out = "# \(meeting.title)\n\n"
        out += "\(meeting.date.formatted(date: .long, time: .shortened)) · \(MeetingFormat.minutes(meeting.duration))\n\n"
        if !meeting.summary.isEmpty {
            out += "## Summary\n\n" + meeting.summary.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        if !meeting.decisions.isEmpty {
            out += "## Decisions\n\n" + meeting.decisions.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        if !meeting.actionItems.isEmpty {
            out += "## Action items\n\n" + meeting.actionItems.map { item in
                "- [\(item.done ? "x" : " ")] \(item.text)" + (item.owner.map { " (\($0))" } ?? "")
            }.joined(separator: "\n") + "\n\n"
        }
        if !meeting.notes.isEmpty {
            out += "## My notes\n\n\(meeting.notes)\n\n"
        }
        if !meeting.lines.isEmpty {
            out += "## Transcript\n\n" + meeting.lines.map { line in
                "**\(line.speaker.rawValue)** (\(MeetingFormat.clock(line.start))): \(line.text)"
            }.joined(separator: "\n\n") + "\n"
        }
        return out
    }
}
