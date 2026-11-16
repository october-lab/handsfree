import ServiceManagement
import SwiftUI

enum Theme {
    static let appName = "Handsfree"

    static let accent = Color(hex: 0x3358D4)
    static let green = Color(hex: 0x4F7A35)
    static let pillGreen = Color(hex: 0x8FC46B)
    static let recordRed = Color(hex: 0xE0533D)
    static let amber = Color(hex: 0xE5A93B)
    static let pill = Color(hex: 0x1D1C1A)

    // The pastel palette from the brief.
    static let cream = Color(hex: 0xFFFBEA)
    static let creamDeep = Color(hex: 0xF3EDD8)
    static let butter = Color(hex: 0xFFD966)
    static let butterPale = Color(hex: 0xFFF1C2)
    static let deepYellow = Color(hex: 0xF5B83D)
    static let ink = Color(hex: 0x2B2A26)
    static let inkSoft = Color(hex: 0x6B665A)
    static let peach = Color(hex: 0xFFD8C2)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// Section heading in small caps, as used across the popover and Settings.
struct SectionLabel: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .kerning(0.5)
            .foregroundStyle(.secondary)
    }
}

/// "Open at login" backed by the system login item for this app.
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("Login item change failed: \(error.localizedDescription)")
        }
    }
}

struct LoginItemToggle: View {
    @State private var enabled = LoginItem.isEnabled

    var body: some View {
        Toggle("Open at login", isOn: $enabled)
            .toggleStyle(.checkbox)
            .onChange(of: enabled) { _, newValue in
                LoginItem.setEnabled(newValue)
                enabled = LoginItem.isEnabled
            }
    }
}
