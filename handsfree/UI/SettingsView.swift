import CleanupAI
import CleanupKit
import SwiftUI

/// The SwiftUI Settings scene (⌘, from the app menu): the same form as the main window.
struct SettingsView: View {
    var body: some View {
        SettingsForm()
            .frame(minWidth: 560, idealWidth: 640, minHeight: 480, idealHeight: 620)
            .appLook()
    }
}

/// Settings as a native grouped form: Dictation, Cleanup, General, then permissions and about.
struct SettingsForm: View {
    @Bindable private var settings = AppSettings.shared
    private let controller = SessionController.shared
    private let permissions = Permissions.shared
    private let history = HistoryStore.shared

    var body: some View {
        Form {
            dictation
            cleanup
            general
            permissionsSection
            about
            #if DEBUG
            debug
            #endif
        }
        .formStyle(.grouped)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }

    // MARK: Dictation

    private var dictation: some View {
        Section("Dictation") {
            Picker(selection: $settings.triggerKey) {
                ForEach(TriggerKey.allCases) { key in
                    Text(key.label).tag(key)
                }
            } label: {
                labelled("Trigger key", "Double-tap to start, tap once to stop, Esc to cancel")
            }
            if settings.triggerKey == .fn {
                Text("macOS uses “press Fn twice” for its own dictation. Change that first in System Settings → Keyboard → Dictation → Shortcut.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.amber)
            }
            LabeledContent("Double-tap speed") {
                HStack(spacing: 8) {
                    Text("Fast").font(.system(size: 11)).foregroundStyle(.secondary)
                    Slider(value: $settings.doubleTapWindow, in: 0.2...0.5)
                        .frame(width: 160)
                    Text("Slow").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Picker("Speech engine", selection: $settings.speechModelChoice) {
                Text("Automatic (Apple)").tag(SpeechModelChoice.automatic)
                Text("Dictation (Apple)").tag(SpeechModelChoice.dictationTranscriber)
                Text("Long-form (Apple)").tag(SpeechModelChoice.speechTranscriber)
            }
            .onChange(of: settings.speechModelChoice) { reloadSpeechEngine() }
            Picker("Stop automatically after", selection: $settings.maxDurationMinutes) {
                ForEach(AppSettings.maxDurationChoices, id: \.self) { minutes in
                    Text(minutes == 1 ? "1 minute" : "\(minutes) minutes").tag(minutes)
                }
            }
        }
    }

    // MARK: Cleanup

    private var cleanup: some View {
        Section("Cleanup") {
            Picker(selection: $settings.cleanupMode) {
                ForEach(CleanupMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            } label: {
                labelled("Mode", settings.cleanupMode.summary)
            }
            Toggle("Show words while I speak", isOn: $settings.showLiveWords)
            if settings.cleanupMode == .smart, FoundationModelsCleaner.availability != .available {
                ModelStatusText(availability: FoundationModelsCleaner.availability)
                    .font(.system(size: 11))
            }
        }
    }

    // MARK: General

    private var general: some View {
        Section("General") {
            Toggle("Start and stop sounds", isOn: $settings.soundsEnabled)
            LoginItemToggle()
            Toggle(isOn: $settings.keepHistory) {
                labelled("Keep history", "Saved only on this Mac · \(history.entries.count) dictations")
            }
            if !history.entries.isEmpty {
                LabeledContent("Saved dictations") {
                    Button("Clear history…", role: .destructive) { history.clear() }
                }
            }
        }
    }

    // MARK: Permissions

    private var permissionsSection: some View {
        Section("Permissions") {
            permissionRow("Microphone", "To hear what you say", granted: permissions.microphone, kind: .microphone)
            permissionRow("Accessibility", "To type text where your cursor is", granted: permissions.accessibility, kind: .accessibility)
            LabeledContent {
                Button("Run setup again") { OnboardingWindow.shared.show() }
            } label: {
                labelled("Setup", "Permissions and the speech model, step by step")
            }
        }
    }

    private func permissionRow(_ title: String, _ detail: String, granted: Bool, kind: Permissions.Kind) -> some View {
        LabeledContent {
            if granted {
                Label("Allowed", systemImage: "checkmark")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(Theme.green)
            } else {
                Button("Allow…") { permissions.request(kind) }
                    .buttonStyle(.yellow)
            }
        } label: {
            labelled(title, detail)
        }
    }

    // MARK: About

    private var about: some View {
        Section("About") {
            LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
            if let locale = controller.speech.localeIdentifier {
                LabeledContent("Speech language", value: Locale.current.localizedString(forIdentifier: locale) ?? locale)
            }
            Text("Everything runs on your Mac. No server, no account, and no audio leaves the device.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    #if DEBUG
    /// Debug builds only: how the last dictation was handled.
    private var debug: some View {
        Section("Debug · last dictation") {
            LabeledContent("Recogniser in use", value: controller.speech.modelName ?? "none")
            if let log = controller.lastLog {
                LabeledContent("Locale", value: log.locale)
                LabeledContent("Recogniser", value: log.speechModel)
                LabeledContent("Mode", value: "\(log.cleanupMode) / \(log.contextMode)")
                LabeledContent("Words", value: "\(log.words)")
                LabeledContent("Flags", value: log.reasons.isEmpty ? "none" : log.reasons.joined(separator: ", "))
                LabeledContent("Model", value: log.aiOutcome)
                LabeledContent("Stop to ready", value: "\(log.stopToReadyMilliseconds) ms")
                if let texts = log.texts {
                    LabeledContent("Preview") { Text(texts.preview).textSelection(.enabled) }
                    LabeledContent("Recogniser text") { Text(texts.raw).textSelection(.enabled) }
                    LabeledContent("Cleaned") { Text(texts.cleaned).textSelection(.enabled) }
                }
            } else {
                Text("Nothing yet. Dictate once and come back.").foregroundStyle(.secondary)
            }
        }
    }
    #endif

    // MARK: Pieces

    private func labelled(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func reloadSpeechEngine() {
        Task {
            await controller.speech.reset()
            await controller.speech.prepare()
            if controller.speech.status == .needsDownload {
                try? await controller.speech.downloadModel()
            }
        }
    }
}

struct ModelStatusText: View {
    let availability: FoundationModelsCleaner.Availability

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: availability == .available ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(availability == .available ? Theme.green : Theme.amber)
            Text(message)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var message: String {
        switch availability {
        case .available:
            "Apple Intelligence is on. Smart cleanup runs entirely on this Mac."
        case .notEnabled:
            "Apple Intelligence is off, so cleanup is basic. Turn it on in System Settings → Apple Intelligence & Siri."
        case .notReady:
            "The Apple Intelligence model is still downloading. Cleanup is basic until it finishes."
        case .notEligible:
            "This Mac doesn't support Apple Intelligence, so cleanup is basic."
        }
    }
}

// MARK: - Dictionary

struct DictionaryPane: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionLabel("Personal dictionary")
            Text("Names and jargon the speech engine gets wrong. The right-hand spelling is also given to the engine as a hint.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach($settings.dictionary) { $entry in
                HStack(spacing: 8) {
                    TextField("When it hears", text: $entry.heard)
                    Image(systemName: "arrow.right")
                        .foregroundStyle(.secondary)
                    TextField("Write", text: $entry.replacement)
                    Button {
                        settings.dictionary.removeAll { $0.id == entry.id }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Remove entry")
                }
                .textFieldStyle(.roundedBorder)
            }

            Button("Add word") {
                settings.dictionary.append(DictionaryEntry(heard: "", replacement: ""))
            }
            .buttonStyle(.softYellow)

            Divider().padding(.vertical, 6)
            SectionLabel("Repeats to keep")
            Text("Cleanup removes stutters like “the the”. These repeats are on purpose, so they stay.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            AllowlistEditor(items: $settings.repeatAllowlist)
        }
    }
}

/// Chips for the repeat allowlist, with a field to add more.
private struct AllowlistEditor: View {
    @Binding var items: [String]
    @State private var newItem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FlowLayout(spacing: 6) {
                ForEach(items, id: \.self) { item in
                    HStack(spacing: 4) {
                        Text(item)
                        Button {
                            items.removeAll { $0 == item }
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(item)")
                    }
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Theme.mint, in: Capsule())
                }
            }
            HStack(spacing: 8) {
                TextField("Add a repeat, like “ha ha”", text: $newItem)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
                    .onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(.softYellow)
                    .disabled(newItem.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func add() {
        let item = newItem.trimmingCharacters(in: .whitespaces).lowercased()
        guard !item.isEmpty, !items.contains(item) else { return }
        items.append(item)
        newItem = ""
    }
}

/// Lays chips out in rows, wrapping when a row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row {
        var indices: [Int] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            var row = rows[rows.count - 1]
            if !row.indices.isEmpty, row.width + spacing + size.width > width {
                let y = row.y + row.height + spacing
                rows.append(Row(y: y))
                row = rows[rows.count - 1]
            }
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
