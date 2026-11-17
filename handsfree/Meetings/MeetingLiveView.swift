import AppKit
import SwiftUI

/// The meeting being recorded: My notes on the left, the live transcript in the inspector.
struct MeetingRecordingView: View {
    let back: () -> Void

    @Bindable private var recorder = MeetingRecorder.shared
    @State private var renaming = false
    @State private var newTitle = ""

    var body: some View {
        content
            .navigationTitle(recorder.title)
            .toolbar { toolbar }
            .inspector(isPresented: .constant(recorder.isRecording)) {
                LiveTranscriptInspector(lines: recorder.lines, pending: recorder.pending)
                    .inspectorColumnWidth(320)
            }
            .alert("Rename meeting", isPresented: $renaming) {
                TextField("Title", text: $newTitle)
                Button("Rename") {
                    let title = newTitle.trimmingCharacters(in: .whitespaces)
                    if !title.isEmpty { recorder.title = title }
                }
                Button("Cancel", role: .cancel) {}
            }
    }

    @ViewBuilder
    private var content: some View {
        switch recorder.phase {
        case .needsSystemAudio(let asked):
            SystemAudioSetup(asked: asked)
        case .starting:
            status("Getting ready…")
        case .finishing:
            status("Saving your notes…")
        case .recording, .idle:
            notes
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 10) {
            controls
            Text("My notes")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            ZStack(alignment: .topLeading) {
                if recorder.notes.isEmpty {
                    Text("Jot anything. Your notes guide the summary.")
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $recorder.notes)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
            }
            if let error = recorder.errorMessage {
                Text("Couldn't start: \(error)").font(.system(size: 11)).foregroundStyle(Theme.recordRed)
            }
            AskField(context: .live)
        }
        .padding(20)
    }

    private var source: String {
        let time = (recorder.startedAt ?? Date()).formatted(date: .omitted, time: .shortened)
        return recorder.fromCalendar ? "From calendar · \(time)" : "Started \(time)"
    }

    private func status(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button(action: back) { Image(systemName: "chevron.left") }
                .help("Meeting notes (recording continues)")
        }
    }

    /// Recording status and controls, at the top of the note.
    private var controls: some View {
        HStack(spacing: 10) {
            PulsingDot(paused: recorder.isPaused)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text("\(recorder.isPaused ? "Paused" : "Recording") \(MeetingFormat.clock(recorder.elapsed(at: context.date)))")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
            }
            Text(source).font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
            Menu {
                Button("Rename…") {
                    newTitle = recorder.title
                    renaming = true
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            Button {
                recorder.togglePause()
            } label: {
                Label(recorder.isPaused ? "Resume" : "Pause", systemImage: recorder.isPaused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(.sidebarAction(prominent: false))
            .fixedSize()
            Button {
                Task { await MeetingStore.shared.stopAndSave() }
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .buttonStyle(.sidebarAction(prominent: true))
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.recordRed.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Setup

/// First start only: system audio, so the notes include the other people on the call.
private struct SystemAudioSetup: View {
    let asked: Bool
    private let recorder = MeetingRecorder.shared

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    if asked {
                        Button("Reopen \(Theme.appName)") { recorder.reopenApp() }
                            .buttonStyle(.yellow)
                    } else {
                        Button("Turn on") { recorder.turnOnSystemAudio() }
                            .buttonStyle(.yellow)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("System audio", systemImage: "waveform")
                        Text(asked
                             ? "Allow \(Theme.appName) in Screen & System Audio Recording, then reopen the app."
                             : "Capture what others say on the call")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent {
                    Button("Record my mic only") { recorder.recordMicOnly() }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Without system audio")
                        Text("Only your side of the call is noted").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Complete setup to start the note taker")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("Needed once. Always ask people before taking notes.")
                        .font(.system(size: 12))
                }
                .padding(.bottom, 6)
            }
            Section {
                Button("Cancel") { recorder.cancelSetup() }
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Live transcript

private struct LiveTranscriptInspector: View {
    let lines: [TranscriptLine]
    let pending: [Speaker: String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Live transcript").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if lines.isEmpty, pending.isEmpty {
                            Text("Listening… words show up here as people talk.")
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                        }
                        ForEach(lines) { line in
                            TranscriptLineRow(line: line, showsTime: false)
                            Divider()
                        }
                        ForEach([Speaker.me, .others], id: \.self) { speaker in
                            if let text = pending[speaker], !text.isEmpty {
                                TranscriptLineRow(line: TranscriptLine(speaker: speaker, start: 0, text: text + "…"), showsTime: false)
                                    .opacity(0.55)
                            }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                }
                .onChange(of: lines.count) { proxy.scrollTo("end") }
            }
            Text("Let people know you're taking notes. Audio is not kept.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }
}

/// "Others   I think we can drop…" with a hairline below in lists.
struct TranscriptLineRow: View {
    let line: TranscriptLine
    let showsTime: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if showsTime {
                Text(MeetingFormat.clock(line.start))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)
            }
            Text(line.speaker.rawValue)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(line.speaker == .others ? Color(hex: 0x9A6B00) : .primary)
                .frame(width: 44, alignment: .leading)
            Text(line.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 7)
    }
}
