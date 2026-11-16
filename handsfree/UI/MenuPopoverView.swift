import CleanupAI
import CleanupKit
import SwiftUI

struct MenuPopoverView: View {
    @Bindable private var settings = AppSettings.shared
    private let controller = SessionController.shared
    private let permissions = Permissions.shared

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            startButton
            hint
            Divider()
            lastDictation
            Divider()
            toggles
            Divider()
            footer
        }
        .padding(18)
        .frame(width: 330)
    }

    private var header: some View {
        HStack {
            Text(Theme.appName)
                .font(.system(size: 16, weight: .semibold))
            Spacer()
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(statusText)
                .font(.system(size: 13))
                .foregroundStyle(statusColor)
        }
    }

    private var startButton: some View {
        Button {
            if !permissions.allGranted || !settings.onboardingDone {
                closePopover()
                OnboardingWindow.shared.show()
            } else {
                closePopover()
                controller.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: controller.state == .listening ? "stop.fill" : "mic")
                Text(buttonTitle)
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                controller.state == .listening ? Theme.recordRed : Theme.accent,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(controller.state == .processing || controller.state == .inserting)
    }

    private var hint: some View {
        Text("or double-tap **\(settings.triggerKey.shortLabel)** anywhere · tap once to stop")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var lastDictation: some View {
        SectionLabel("Last dictation")
        if let last = controller.lastDictation {
            Text(last.text)
                .font(.system(size: 13))
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack {
                Text(caption(for: last))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    controller.copyLastDictation()
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
            }
        } else {
            Text("Nothing yet. It stays on this Mac and is forgotten when you quit.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var toggles: some View {
        VStack(spacing: 10) {
            row("Smart cleanup", isOn: Binding(
                get: { settings.cleanupMode == .smart },
                set: { settings.cleanupMode = $0 ? .smart : .light }
            ))
            row("Start and stop sounds", isOn: $settings.soundsEnabled)
        }
    }

    private var footer: some View {
        HStack {
            Button("Settings…") {
                closePopover()
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            Spacer()
            Button("Quit") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .font(.system(size: 13))
    }

    private func row(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
            Spacer()
            Toggle(title, isOn: isOn)
                .toggleStyle(.checkbox)
                .labelsHidden()
        }
    }

    private func caption(for last: LastDictation) -> String {
        let time = last.date.formatted(.relative(presentation: .named))
        let place = last.inserted ? "Inserted into" : "Copied for"
        if let app = last.appName {
            return "\(place) \(app) · \(time)"
        }
        return last.inserted ? "Inserted · \(time)" : "Copied · \(time)"
    }

    /// Close the popover and hand focus back, so the paste lands in the user's app.
    private func closePopover() {
        dismiss()
        NSApp.deactivate()
    }

    private var needsSetup: Bool {
        !permissions.allGranted || !settings.onboardingDone
    }

    private var buttonTitle: String {
        if needsSetup { return "Finish setup" }
        switch controller.state {
        case .idle: return "Start dictation"
        case .listening: return "Stop and insert"
        case .processing, .inserting: return "Cleaning up…"
        }
    }

    private var statusText: String {
        if needsSetup { return "Needs setup" }
        switch controller.state {
        case .idle: return "Ready"
        case .listening: return "Listening"
        case .processing, .inserting: return "Cleaning up"
        }
    }

    private var statusColor: Color {
        if needsSetup { return Theme.amber }
        return controller.state == .listening ? Theme.recordRed : Theme.green
    }
}
