import AppKit
import SwiftUI

@main
struct handsfreeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The menu bar icon and popover are AppKit: see StatusBarController.
        Settings {
            SettingsView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Permissions.shared.startPolling()
        SessionController.shared.bootstrap()
        StatusBarController.shared.install()
        CalendarWatcher.shared.startIfConnected()
        if !AppSettings.shared.onboardingDone {
            OnboardingWindow.shared.show()
        }
    }

    /// The app lives in the menu bar and has no Dock icon, so opening it again from Finder,
    /// Spotlight or Xcode shows the main window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if AppSettings.shared.onboardingDone {
            MainWindow.shared.show()
        } else {
            OnboardingWindow.shared.show()
        }
        return false
    }
}
