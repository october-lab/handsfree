import AppKit
import CleanupAI
import CleanupKit
import SwiftUI

/// Hosts onboarding in a plain window, since a menu bar app has no main window of its own.
final class OnboardingWindow {
    static let shared = OnboardingWindow()

    private var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 660, height: 560),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "Welcome to \(Theme.appName)"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: OnboardingView { [weak self] in
                self?.window?.close()
            })
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct OnboardingView: View {
    let onFinish: () -> Void

    @Bindable private var settings = AppSettings.shared
    private let permissions = Permissions.shared
    private let controller = SessionController.shared

    @State private var step = 0
    @State private var practiceText = ""
    @State private var downloadError: String?

    private static let stepCount = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<Self.stepCount, id: \.self) { index in
                    Capsule()
                        .fill(index <= step ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.quaternary))
                        .frame(width: 26, height: 4)
                }
            }
            .padding(.bottom, 28)
            .accessibilityLabel("Step \(step + 1) of \(Self.stepCount)")

            Group {
                switch step {
                case 0: welcome
                case 1: permissionsStep
                case 2: modelStep
                default: triggerStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack {
                if step > 0 {
                    Button("Back") { step -= 1 }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(step == Self.stepCount - 1 ? "Finish" : "Continue") {
                    if step == Self.stepCount - 1 {
                        settings.onboardingDone = true
                        onFinish()
                    } else {
                        step += 1
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .controlSize(.large)
                .disabled((step == 1 && !permissions.allGranted) || (step == 2 && !speechSettled))
            }
        }
        .padding(.horizontal, 48)
        .padding(.top, 44)
        .padding(.bottom, 32)
        .frame(width: 660, height: 560)
    }

    /// The speech model is either usable or known to be unavailable, so there's nothing to wait for.
    private var speechSettled: Bool {
        controller.speech.status == .ready || controller.speech.status == .unsupported
    }

    private func downloadSpeechModel() {
        downloadError = nil
        Task {
            do {
                try await controller.speech.downloadModel()
            } catch {
                downloadError = "Download failed: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("Dictate into any app", subtitle: "Double-tap a key, talk, tap once. Clean text appears at your cursor.")
            bullet("lock.shield", "Fully on-device", "Your voice and text never leave this Mac. No account, no server.")
            bullet("hand.tap", "Hands-free", "No holding a key down while you talk.")
            bullet("text.cursor", "Works everywhere", "Any text field in any app.")
        }
    }

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("Two permissions, then you're set", subtitle: "Everything runs on your Mac. Your voice and text never leave it.")
            PermissionList()
            if !permissions.accessibility {
                Text("If the Accessibility switch is on but still shows here as needed, quit and reopen \(Theme.appName).")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var triggerStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("Pick your trigger key", subtitle: "Double-tap it to start, tap once to stop, Esc to cancel.")
            Picker("Trigger key", selection: $settings.triggerKey) {
                ForEach(TriggerKey.allCases) { key in
                    Text(key.label).tag(key)
                }
            }
            .labelsHidden()
            .frame(width: 220)
            if settings.triggerKey == .fn {
                Text("macOS uses “press Fn twice” for its own dictation. Change that first in System Settings → Keyboard → Dictation → Shortcut.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Try it here: click in the box, then double-tap \(settings.triggerKey.shortLabel).")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            TextEditor(text: $practiceText)
                .font(.system(size: 14))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 130)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            LoginItemToggle()
        }
    }

    private var modelStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            title("Getting the speech model", subtitle: "It lives on your Mac. If it isn't there yet, this is a one-time download.")

            card {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Speech model").fontWeight(.semibold)
                    speechStatus
                    if let downloadError {
                        Text(downloadError)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.recordRed)
                    }
                }
            }
            card {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Smart cleanup").fontWeight(.semibold)
                    ModelStatusText(availability: FoundationModelsCleaner.availability)
                }
            }
        }
        .task {
            await controller.speech.prepare()
            if controller.speech.status == .needsDownload {
                downloadSpeechModel()
            }
        }
    }

    @ViewBuilder
    private var speechStatus: some View {
        switch controller.speech.status {
        case .ready:
            Label("Installed and ready", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.green)
        case .unknown:
            ProgressView().controlSize(.small)
        case .needsDownload:
            HStack {
                Text("Not downloaded yet")
                Spacer()
                Button(downloadError == nil ? "Download" : "Try again") {
                    downloadSpeechModel()
                }
            }
        case .downloading(let fraction):
            ProgressView(value: fraction) {
                Text("Downloading…")
            }
        case .unsupported:
            Label("Speech recognition isn't available for your language on this Mac.", systemImage: "exclamationmark.circle")
                .foregroundStyle(Theme.amber)
        }
    }

    // MARK: Pieces

    private func title(_ text: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .font(.system(size: 26, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 8)
    }

    private func bullet(_ icon: String, _ heading: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(Theme.accent)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(heading).fontWeight(.semibold)
                Text(detail).foregroundStyle(.secondary)
            }
            .font(.system(size: 14))
        }
        .padding(.vertical, 4)
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .font(.system(size: 13))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.quaternary))
    }
}

/// The permission cards. The first one still missing is highlighted and gets the button.
struct PermissionList: View {
    private let permissions = Permissions.shared

    private static let rows: [(kind: Permissions.Kind, title: String, reason: String)] = [
        (.microphone, "Microphone", "To hear what you say"),
        (.accessibility, "Accessibility", "To notice your double-tap and type the text at your cursor"),
    ]

    var body: some View {
        let current = Self.rows.first { !permissions.isGranted($0.kind) }?.title
        VStack(spacing: 10) {
            ForEach(Self.rows, id: \.title) { row in
                let granted = permissions.isGranted(row.kind)
                let isCurrent = row.title == current
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title)
                            .font(.system(size: 14, weight: .semibold))
                        Text(row.reason)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if granted {
                        Text("Allowed ✓")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.green)
                    } else if isCurrent {
                        Button(row.kind == .microphone ? "Allow" : "Open System Settings") {
                            permissions.request(row.kind)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                    } else {
                        Text("Next")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isCurrent ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.quaternary), lineWidth: isCurrent ? 2 : 1)
                )
            }
        }
    }
}
