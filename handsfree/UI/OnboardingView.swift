import AppKit
import SwiftUI

/// The setup window: a small centered window, separate from the main window.
final class OnboardingWindow {
    static let shared = OnboardingWindow()

    private var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "Set up \(Theme.appName)"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = NSHostingView(rootView: OnboardingView { [weak self] in
                self?.window?.close()
                MainWindow.shared.show(.home)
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

    private let settings = AppSettings.shared
    private let permissions = Permissions.shared
    private let speech = SessionController.shared.speech

    @State private var downloadError: String?

    private enum Step: Int, CaseIterable {
        case microphone, accessibility, speechModel
    }

    var body: some View {
        VStack(spacing: 0) {
            AppMark(size: 56)
                .padding(.top, 44)
            Text("Set up \(Theme.appName)")
                .font(.system(size: 20, weight: .semibold))
                .padding(.top, 16)
            Text("Three steps. Everything stays on this Mac.")
                .foregroundStyle(.secondary)
                .padding(.top, 4)

            Form {
                Section {
                    row(.microphone, "Microphone", "To hear what you say")
                    row(.accessibility, "Accessibility", "To type text where your cursor is")
                    row(.speechModel, "Speech model", speechDetail)
                } footer: {
                    if let hint {
                        Text(hint).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .padding(.horizontal, 12)

            Spacer(minLength: 0)

            HStack {
                Text(currentStep.map { "Step \($0.rawValue + 1) of 3" } ?? "All set")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Continue") {
                    settings.onboardingDone = true
                    onFinish()
                }
                .buttonStyle(.yellow)
                .disabled(currentStep != nil)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 24)
        }
        .frame(width: 560, height: 520)
        .font(.system(size: 13))
        .tint(Theme.accent)
        .preferredColorScheme(.light)
        .task {
            await speech.prepare()
            if speech.status == .needsDownload, permissions.allGranted {
                download()
            }
        }
    }

    // MARK: Rows

    private func row(_ step: Step, _ title: String, _ detail: String) -> some View {
        LabeledContent {
            status(for: step)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func status(for step: Step) -> some View {
        if isDone(step) {
            Label(step == .speechModel ? "Ready" : "Allowed", systemImage: "checkmark")
                .foregroundStyle(Theme.green)
        } else if step == currentStep {
            switch step {
            case .microphone:
                Button("Allow…") { permissions.request(.microphone) }.buttonStyle(.yellow)
            case .accessibility:
                Button("Allow…") { permissions.request(.accessibility) }.buttonStyle(.yellow)
            case .speechModel:
                speechAction
            }
        } else {
            Text("Next").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var speechAction: some View {
        switch speech.status {
        case .downloading(let fraction):
            ProgressView(value: fraction).frame(width: 110)
        case .unknown:
            ProgressView().controlSize(.small)
        default:
            Button(downloadError == nil ? "Download…" : "Try again") { download() }
                .buttonStyle(.yellow)
        }
    }

    // MARK: State

    private func isDone(_ step: Step) -> Bool {
        switch step {
        case .microphone: permissions.microphone
        case .accessibility: permissions.accessibility
        // A language the engine can't do won't get better by waiting.
        case .speechModel: speech.status == .ready || speech.status == .unsupported
        }
    }

    private var currentStep: Step? {
        Step.allCases.first { !isDone($0) }
    }

    private var speechDetail: String {
        switch speech.status {
        case .unsupported: "Not available for your language on this Mac"
        case .downloading: "Downloading once, then it works offline"
        default: "To turn speech into text on this Mac"
        }
    }

    private var hint: String? {
        if let downloadError { return downloadError }
        if currentStep == .accessibility {
            return "If Accessibility is already on but still shows here, quit and reopen \(Theme.appName)."
        }
        return nil
    }

    private func download() {
        downloadError = nil
        Task {
            do {
                try await speech.downloadModel()
            } catch {
                downloadError = "Download failed: \(error.localizedDescription)"
            }
        }
    }
}
