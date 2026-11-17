import AppKit
import SwiftData
import SwiftUI

enum MainSection: String, CaseIterable, Identifiable {
    case home = "Home"
    case meetings = "Meeting notes"
    case dictionary = "Dictionary"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: "house"
        case .meetings: "list.bullet.rectangle"
        case .dictionary: "character.book.closed"
        case .settings: "gearshape"
        }
    }
}

/// The app's main window: a native sidebar and toolbar. Opened from the menu bar or by
/// launching the app again.
final class MainWindow {
    static let shared = MainWindow()

    private var window: NSWindow?
    private let selection = MainSelection()

    func show(_ section: MainSection? = nil) {
        if let section {
            selection.section = section
        }
        if window == nil {
            let controller = NSHostingController(rootView: MainView(selection: selection).withMeetingStore())
            // Lets SwiftUI's toolbar and title reach this AppKit window.
            controller.sceneBridgingOptions = [.toolbars, .title]
            let window = NSWindow(contentViewController: controller)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.title = Theme.appName
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.minSize = NSSize(width: 820, height: 520)
            window.setContentSize(NSSize(width: 980, height: 640))
            window.setFrameAutosaveName("MainWindow")
            if !window.setFrameUsingName("MainWindow") {
                window.center()
            }
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// The note taker screen for the meeting being recorded.
    func showLiveMeeting() {
        selection.meetingRoute = .live
        show(.meetings)
    }

    func showMeeting(_ id: UUID) {
        selection.meetingRoute = .detail(id)
        show(.meetings)
    }
}

@Observable
final class MainSelection {
    var section: MainSection = .home
    var meetingRoute: MeetingRoute = .list
}

struct MainView: View {
    @Bindable var selection: MainSelection

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: selection)
                .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            detail
        }
        .appLook()
    }

    @ViewBuilder
    private var detail: some View {
        switch selection.section {
        case .home:
            HomeView(selection: selection)
        case .meetings:
            MeetingsView(selection: selection)
        case .dictionary:
            ScrollView {
                DictionaryPane()
                    .padding(24)
                    .frame(maxWidth: 640, alignment: .leading)
            }
            .navigationTitle("Dictionary")
        case .settings:
            SettingsForm()
                .navigationTitle("Settings")
        }
    }
}

private struct Sidebar: View {
    @Bindable var selection: MainSelection
    private let recorder = MeetingRecorder.shared
    private let permissions = Permissions.shared

    var body: some View {
        List {
            ForEach(MainSection.allCases) { item in
                HStack {
                    Label(item.rawValue, systemImage: item.icon)
                    Spacer()
                    if item == .meetings, recorder.isRecording {
                        PulsingDot(paused: recorder.isPaused)
                    }
                }
                    .font(.system(size: 13, weight: selection.section == item ? .medium : .regular))
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selection.section = item
                        if item == .meetings, !recorder.isActive {
                            selection.meetingRoute = .list
                        }
                    }
                    .listRowBackground(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(selection.section == item ? Theme.selection : .clear)
                            .padding(.horizontal, 10)
                    )
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Theme.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                if recorder.isActive {
                    LiveMeetingCard { MainWindow.shared.showLiveMeeting() }
                }
                SidebarActions()
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 6, height: 6)
                    Text(statusText).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }

    private var statusText: String {
        if recorder.isRecording { return "Taking notes · on-device" }
        return permissions.allGranted ? "Ready · on-device" : "Needs setup"
    }

    private var statusColor: Color {
        if recorder.isRecording { return Theme.recordRed }
        return permissions.allGranted ? Theme.green : Theme.amber
    }
}

extension View {
    /// System font, yellow as accent only, light appearance.
    func appLook() -> some View {
        self
            .font(.system(size: 13))
            .tint(Theme.accent)
            .preferredColorScheme(.light)
    }

    /// Gives SwiftData queries the meetings store.
    @ViewBuilder
    func withMeetingStore() -> some View {
        if let container = MeetingStore.shared.container {
            modelContainer(container)
        } else {
            self
        }
    }
}

// MARK: - Home

private struct HomeView: View {
    @Bindable var selection: MainSelection

    private let settings = AppSettings.shared
    private let history = HistoryStore.shared
    @Query(filter: #Predicate<Meeting> { !$0.isRecording }, sort: \Meeting.date, order: .reverse)
    private var meetings: [Meeting]

    @State private var search = ""
    @State private var showAllDictations = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                stats
                dictations
                recentMeetings
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: 900, alignment: .leading)
        }
        .navigationTitle("Home")
        .searchable(text: $search, placement: .toolbar, prompt: "Search")
    }

    // MARK: Stats

    private var stats: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            stat(history.wordsThisWeek, "words this week")
            Divider().frame(height: 14)
            stat(history.entries.count, "dictations")
            Divider().frame(height: 14)
            stat(meetings.count, meetings.count == 1 ? "meeting" : "meetings")
            Spacer()
            Text("Double-tap \(settings.triggerKey.symbol) anywhere to dictate")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value.formatted()).font(.system(size: 18, weight: .semibold))
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    // MARK: Dictations

    private var filteredDictations: [HistoryEntry] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return history.entries }
        return history.entries.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    private var dictations: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Recent dictations", seeAll: filteredDictations.count > 5 ? $showAllDictations : nil)
            if !settings.keepHistory {
                emptyRow("History is off. Turn on “Keep history” in Settings to see dictations here.")
            } else if filteredDictations.isEmpty {
                emptyRow(search.isEmpty ? "Nothing yet — double-tap \(settings.triggerKey.symbol) and say hi." : "No dictations match.")
            } else {
                ForEach(showAllDictations ? filteredDictations : Array(filteredDictations.prefix(5))) { entry in
                    DictationRow(entry: entry)
                    Divider()
                }
            }
        }
    }

    // MARK: Meetings

    private var filteredMeetings: [Meeting] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return meetings }
        return meetings.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.notes.localizedCaseInsensitiveContains(query)
        }
    }

    private var recentMeetings: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Recent meeting notes").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Button("See all") {
                    selection.meetingRoute = .list
                    selection.section = .meetings
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
            }
            .padding(.bottom, 6)
            Divider()
            if filteredMeetings.isEmpty {
                emptyRow(search.isEmpty ? "No meeting notes yet. Start one when a call begins." : "No meeting notes match.")
            }
            ForEach(filteredMeetings.prefix(5)) { meeting in
                MeetingListRow(meeting: meeting) { MainWindow.shared.showMeeting(meeting.id) }
                Divider()
            }
        }
    }

    // MARK: Pieces

    private func sectionHeader(_ title: String, seeAll: Binding<Bool>?) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if let seeAll {
                    Button(seeAll.wrappedValue ? "Show less" : "See all") { seeAll.wrappedValue.toggle() }
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                }
            }
            Divider()
        }
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .padding(.vertical, 12)
    }
}

private struct DictationRow: View {
    let entry: HistoryEntry
    @State private var copied = false
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(entry.date.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            Text(entry.text)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(entry.text)
            Text(entry.appName ?? "")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .leading)
            HStack(spacing: 8) {
                Button {
                    HistoryStore.shared.delete(entry)
                } label: {
                    Image(systemName: "trash")
                }
                .opacity(hovering ? 1 : 0)
                .help("Delete")
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.text, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.2))
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
                .help("Copy")
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// One meeting in a list: icon, title, when and how long, action items.
struct MeetingListRow: View {
    let meeting: Meeting
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "doc.text")
                    .font(.system(size: 11))
                    .frame(width: 22, height: 22)
                    .background(Theme.selection, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                Text(meeting.title)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(MeetingFormat.day(meeting.date)) · \(MeetingFormat.minutes(meeting.duration))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 130, alignment: .leading)
                Text(actionCount)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 90, alignment: .leading)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var actionCount: String {
        switch meeting.actionItems.count {
        case 0: ""
        case 1: "1 action item"
        default: "\(meeting.actionItems.count) action items"
        }
    }
}

// MARK: - Sidebar actions

/// The two main actions, always one click away: dictate, and take meeting notes.
private struct SidebarActions: View {
    private let controller = SessionController.shared
    private let recorder = MeetingRecorder.shared
    private let settings = AppSettings.shared

    var body: some View {
        VStack(spacing: 6) {
            Button { controller.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: controller.state == .listening ? "stop.fill" : "mic.fill")
                    Text(dictateTitle)
                    Spacer(minLength: 0)
                    Text("\(settings.triggerKey.symbol)\(settings.triggerKey.symbol)")
                        .font(.system(size: 11))
                        .opacity(0.6)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.sidebarAction(prominent: true))
            .disabled(controller.state == .processing || controller.state == .inserting)
            .help("Or double-tap \(settings.triggerKey.symbol) anywhere")

            if !recorder.isActive {
                Button { recorder.begin() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "record.circle")
                            .foregroundStyle(Theme.recordRed)
                        Text("Take meeting notes")
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.sidebarAction(prominent: false))
                .help("Transcribes you and the call on this Mac, then summarises it")
            }
        }
    }

    private var dictateTitle: String {
        switch controller.state {
        case .listening: "Stop dictating"
        case .processing, .inserting: "Cleaning up…"
        case .idle: "Dictate"
        }
    }
}

/// Shown in the sidebar while a meeting is being recorded: timer, Pause and Stop.
private struct LiveMeetingCard: View {
    let open: () -> Void
    private let recorder = MeetingRecorder.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: open) {
                HStack(spacing: 7) {
                    PulsingDot(paused: recorder.isPaused || !recorder.isRecording)
                    VStack(alignment: .leading, spacing: 1) {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(recorder.isRecording
                                 ? "\(recorder.isPaused ? "Paused" : "Recording") \(MeetingFormat.clock(recorder.elapsed(at: context.date)))"
                                 : "Setting up…")
                                .font(.system(size: 12, weight: .semibold))
                                .monospacedDigit()
                        }
                        Text(recorder.title)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open the meeting note")

            if recorder.isRecording {
                HStack(spacing: 6) {
                    Button(recorder.isPaused ? "Resume" : "Pause") { recorder.togglePause() }
                        .buttonStyle(.sidebarAction(prominent: false))
                    Button("Stop") { Task { await MeetingStore.shared.stopAndSave() } }
                        .buttonStyle(.sidebarAction(prominent: true))
                }
            }
        }
        .padding(10)
        .background(.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.recordRed.opacity(0.35)))
    }
}

/// A red dot that gently pulses while recording; grey and still when paused.
struct PulsingDot: View {
    var paused = false
    @State private var on = false

    var body: some View {
        Circle()
            .fill(paused ? Color.secondary : Theme.recordRed)
            .frame(width: 8, height: 8)
            .opacity(paused ? 1 : (on ? 0.35 : 1))
            .animation(paused ? .default : .easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}

/// Full-width sidebar buttons: yellow for the main action, white with a hairline otherwise.
struct SidebarActionStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: prominent ? .semibold : .regular))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(prominent ? Theme.accent : Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(prominent ? Color.clear : Theme.line)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == SidebarActionStyle {
    static func sidebarAction(prominent: Bool) -> SidebarActionStyle { SidebarActionStyle(prominent: prominent) }
}
