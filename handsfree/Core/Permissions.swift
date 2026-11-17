import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Observation

/// Tracks the two system permissions and re-checks them live so the UI can show a tick
/// as soon as the user comes back from System Settings.
@Observable
final class Permissions {
    static let shared = Permissions()

    enum Kind {
        case microphone, accessibility

        var settingsAnchor: String {
            switch self {
            case .microphone: "Privacy_Microphone"
            case .accessibility: "Privacy_Accessibility"
            }
        }
    }

    private(set) var microphone = false
    private(set) var accessibility = false

    var allGranted: Bool { microphone && accessibility }

    private var timer: Timer?

    private init() {
        refresh()
    }

    func startPolling() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { Permissions.shared.refresh() }
        }
    }

    func refresh() {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let ax = AXIsProcessTrusted()
        if mic != microphone { microphone = mic }
        if ax != accessibility { accessibility = ax }
    }

    func isGranted(_ kind: Kind) -> Bool {
        switch kind {
        case .microphone: microphone
        case .accessibility: accessibility
        }
    }

    /// Asks for the permission. Shows the system prompt where one exists, and opens the
    /// matching System Settings pane when the user has to flip the switch themselves.
    func request(_ kind: Kind) {
        switch kind {
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                Task {
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                    refresh()
                }
            } else {
                openSettings(.microphone)
            }
        case .accessibility:
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            openSettings(.accessibility)
        }
    }

    func openSettings(_ kind: Kind) {
        openSystemSettings(anchor: kind.settingsAnchor)
    }

    /// Opens a page of System Settings → Privacy & Security, such as "Privacy_ScreenCapture".
    func openSystemSettings(anchor: String) {
        let string = "x-apple.systempreferences:com.apple.preference.security?\(anchor)"
        if let url = URL(string: string) {
            NSWorkspace.shared.open(url)
        }
    }
}
