import ServiceManagement
import SwiftUI

enum Theme {
    static let appName = "Handsfree"

    /// Buttons, selection and progress. Text on it is always ink.
    static let accent = Color(hex: 0xF5C443)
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
    static let inkMid = Color(hex: 0x4A463D)
    static let mint = Color(hex: 0xCDEFD8)
    static let lilac = Color(hex: 0xE3DAF7)
    static let sky = Color(hex: 0xD4E8FA)
    /// Sidebar selection.
    static let selection = Color(hex: 0xFBE7A6)
    static let sidebar = Color(hex: 0xF8F4E3)
    static let line = Color(hex: 0xECE5CC)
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

/// The main action button: deep yellow with ink text, never white text on yellow.
struct YellowButtonStyle: ButtonStyle {
    var prominent = true

    func makeBody(configuration: Configuration) -> some View {
        YellowButton(configuration: configuration, prominent: prominent)
    }

    private struct YellowButton: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: prominent ? .semibold : .regular))
                .foregroundStyle(isEnabled ? Theme.ink : Theme.inkSoft)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    isEnabled ? (prominent ? Theme.accent : Theme.butterPale) : Theme.creamDeep,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .opacity(configuration.isPressed ? 0.75 : 1)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

extension ButtonStyle where Self == YellowButtonStyle {
    static var yellow: YellowButtonStyle { YellowButtonStyle() }
    static var softYellow: YellowButtonStyle { YellowButtonStyle(prominent: false) }
}

/// The app's three-bar mark on a butter tile.
struct AppMark: View {
    var size: CGFloat = 30

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Theme.butter)
            .frame(width: size, height: size)
            .overlay {
                HStack(spacing: size * 0.08) {
                    ForEach([0.3, 0.5, 0.36], id: \.self) { height in
                        Capsule().fill(Theme.ink).frame(width: size * 0.09, height: size * height)
                    }
                }
            }
    }
}
