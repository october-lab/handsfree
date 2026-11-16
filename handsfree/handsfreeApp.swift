import AppKit
import SwiftUI

@main
struct handsfreeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuPopoverView()
        } label: {
            Image(systemName: DictationController.shared.state == .listening ? "mic.fill" : "mic")
                .accessibilityLabel(Theme.appName)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Permissions.shared.startPolling()
        DictationController.shared.bootstrap()
        if !AppSettings.shared.onboardingDone {
            OnboardingWindow.shared.show()
        }
    }
}
