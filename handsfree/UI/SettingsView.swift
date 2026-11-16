import CleanupAI
import CleanupKit
import SwiftUI

struct SettingsView: View {
    private enum Pane: String, CaseIterable, Identifiable {
        case general = "General"
        case cleanup = "Cleanup"
        case dictionary = "Dictionary"
        case permissions = "Permissions"
        case about = "About"

        var id: String { rawValue }
    }

    @State private var pane: Pane = .general

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Pane.allCases) { item in
                    Button {
                        pane = item
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 13, weight: pane == item ? .semibold : .regular))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                pane == item ? Theme.accent.opacity(0.14) : .clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(10)
            .frame(width: 180)
            .background(.quaternary.opacity(0.35))

            Divider()

            ScrollView {
                Group {
                    switch pane {
                    case .general: GeneralPane()
                    case .cleanup: CleanupPane()
                    case .dictionary: DictionaryPane()
                    case .permissions: PermissionsPane()
                    case .about: AboutPane()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(28)
            }
        }
        .frame(width: 760, height: 540)
    }
}

// MARK: - General

private struct GeneralPane: View {
    @Bindable private var settings = AppSettings.shared
    private let controller = SessionController.shared

    @State private var testResult: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionLabel("Shortcut")

            SettingRow("Trigger key") {
                Picker("Trigger key", selection: $settings.triggerKey) {
                    ForEach(TriggerKey.allCases) { key in
                        Text(key.label).tag(key)
                    }
                }
                .labelsHidden()
                .frame(width: 200)
            }
            if settings.triggerKey == .fn {
                Text("macOS uses “press Fn twice” for its own dictation. Change that first in System Settings → Keyboard → Dictation → Shortcut.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.amber)
                    .padding(.leading, 180)
            }
            SettingRow("Gesture", secondary: true) {
                Text("Double-tap to start · tap once to stop · Esc to cancel")
                    .font(.system(size: 13))
            }
            SettingRow("Double-tap speed") {
                HStack(spacing: 10) {
                    Text("Fast").font(.system(size: 12)).foregroundStyle(.secondary)
                    Slider(value: $settings.doubleTapWindow, in: 0.2...0.5)
                        .frame(width: 190)
                    Text("Slow").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            tryIt

            Divider()
            SectionLabel("Recording")

            SettingRow("Stop automatically after") {
                Picker("Stop automatically after", selection: $settings.maxDurationMinutes) {
                    ForEach(AppSettings.maxDurationChoices, id: \.self) { minutes in
                        Text(minutes == 1 ? "1 minute" : "\(minutes) minutes").tag(minutes)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
            }
            SettingRow("Cleanup", secondary: true) {
                Picker("Cleanup", selection: $settings.cleanupMode) {
                    ForEach(CleanupMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                .labelsHidden()
            }

            Divider()

            Toggle("Play start and stop sounds", isOn: $settings.soundsEnabled)
                .toggleStyle(.checkbox)
            Toggle("Show words while I speak", isOn: $settings.showLiveWords)
                .toggleStyle(.checkbox)
            LoginItemToggle()
        }
        .onDisappear { controller.gestureTestArmed = false }
    }

    private var tryIt: some View {
        HStack {
            if controller.gestureTestArmed {
                Text("Double-tap \(settings.triggerKey.shortLabel) now…")
            } else {
                Text("Try it: double-tap your trigger key")
            }
            Spacer()
            if let detected = controller.gestureTestDetectedAt, detected == testResult {
                Text("Detected ✓")
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.green)
            }
            Button(controller.gestureTestArmed ? "Waiting" : "Test") {
                controller.gestureTestArmed = true
                Task {
                    try? await Task.sleep(for: .seconds(6))
                    controller.gestureTestArmed = false
                }
            }
            .disabled(controller.gestureTestArmed)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onChange(of: controller.gestureTestDetectedAt) { _, newValue in
            testResult = newValue
        }
    }
}

private struct SettingRow<Content: View>: View {
    let title: String
    let secondary: Bool
    @ViewBuilder let content: Content

    init(_ title: String, secondary: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.secondary = secondary
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(secondary ? .secondary : .primary)
                .frame(width: 180, alignment: .leading)
            content
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Cleanup

private struct CleanupPane: View {
    @Bindable private var settings = AppSettings.shared
    private let controller = SessionController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionLabel("Cleanup mode")
            Picker("Cleanup mode", selection: $settings.cleanupMode) {
                ForEach(CleanupMode.allCases) { mode in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mode.label)
                        Text(mode.summary)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                    .tag(mode)
                }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            Divider()
            SectionLabel("On-device model")
            ModelStatusText(availability: FoundationModelsCleaner.availability)

            Divider()
            SectionLabel("App-aware tone")
            Text("Casual in chat apps, fuller sentences in mail, and no model rewriting in code editors and terminals. If the model takes too long, the lightly cleaned text is inserted instead.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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

private struct DictionaryPane: View {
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
        }
    }
}

// MARK: - Permissions

private struct PermissionsPane: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Permissions")
            PermissionList()
        }
    }
}

// MARK: - About

private struct AboutPane: View {
    private let controller = SessionController.shared
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Theme.appName)
                .font(.system(size: 20, weight: .semibold))
            Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")")
                .foregroundStyle(.secondary)
            Text("Everything runs on your Mac. There is no server, no account and no audio leaving the device.")
                .fixedSize(horizontal: false, vertical: true)
            if let locale = controller.speech.localeIdentifier {
                Text("Speech language: \(Locale.current.localizedString(forIdentifier: locale) ?? locale)")
                    .foregroundStyle(.secondary)
            }
            Button("Run setup again") {
                OnboardingWindow.shared.show()
            }
            #if DEBUG
            Divider()
            debugSection
            #endif
        }
        .font(.system(size: 13))
    }

    #if DEBUG
    /// Debug builds only: compare the two recognisers and see how the last dictation was handled.
    private var debugSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Debug")
            Picker("Recogniser", selection: $settings.speechModelChoice) {
                ForEach(SpeechModelChoice.allCases) { choice in
                    Text(choice.label).tag(choice)
                }
            }
            .frame(width: 320)
            .onChange(of: settings.speechModelChoice) {
                Task {
                    await controller.speech.reset()
                    await controller.speech.prepare()
                    if controller.speech.status == .needsDownload {
                        try? await controller.speech.downloadModel()
                    }
                }
            }
            Text("In use: \(controller.speech.modelName ?? "none available for this choice")")
                .foregroundStyle(.secondary)

            SectionLabel("Last dictation")
            if let log = controller.lastLog {
                VStack(alignment: .leading, spacing: 4) {
                    logRow("Locale", log.locale)
                    logRow("Recogniser", log.speechModel)
                    logRow("Mode", "\(log.cleanupMode) / \(log.contextMode)")
                    logRow("Words", "\(log.words)")
                    logRow("Flags", log.reasons.isEmpty ? "none" : log.reasons.joined(separator: ", "))
                    logRow("Model", log.aiOutcome)
                    logRow("Stop to ready", "\(log.stopToReadyMilliseconds) ms")
                    if let texts = log.texts {
                        logRow("Preview", texts.preview)
                        logRow("Recogniser text", texts.raw)
                        logRow("Cleaned", texts.cleaned)
                    }
                }
                .textSelection(.enabled)
            } else {
                Text("Nothing yet. Dictate once and come back.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func logRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            Text(value)
        }
    }
    #endif
}
