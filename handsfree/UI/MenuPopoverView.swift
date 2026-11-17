import AppKit
import SwiftUI

/// The menu bar popover: yellow-tinted Liquid Glass over the desktop.
/// Falls back to solid cream when Reduce Transparency is on.
struct MenuPopoverView: View {
    /// Closes the panel. Focus goes straight back to the app the user was in.
    let close: () -> Void

    private let settings = AppSettings.shared
    private let controller = SessionController.shared
    private let permissions = Permissions.shared

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var copied = false

    private static let corner: CGFloat = 18

    var body: some View {
        content
            .frame(width: 300)
    }

    @ViewBuilder
    private var content: some View {
        if reduceTransparency {
            stack
                .foregroundStyle(Theme.ink)
                .background(Theme.cream, in: RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
        } else {
            GlassEffectContainer(spacing: 10) {
                stack
                    .foregroundStyle(textColor)
                    .glassEffect(
                        .regular.tint(Theme.butter.opacity(0.35)),
                        in: .rect(cornerRadius: Self.corner)
                    )
            }
        }
    }

    private var stack: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            HStack(spacing: 10) {
                dictateTile
                noteTakerTile
            }
            if let last = controller.lastDictation?.text ?? HistoryStore.shared.entries.first?.text {
                lastRow(last)
            }
            Rectangle().fill(textColor.opacity(0.15)).frame(height: 1)
            menuRows
        }
        .padding(16)
        .fontDesign(.rounded)
    }

    /// Ink on the warm glass; cream when a dark wallpaper and dark mode make ink hard to read.
    private var textColor: Color {
        colorScheme == .dark ? Theme.cream : Theme.ink
    }

    private var secondaryColor: Color {
        colorScheme == .dark ? Theme.cream.opacity(0.75) : Theme.inkMid
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Text(Theme.appName)
                .font(.system(size: 15, weight: .bold))
            Spacer()
            Circle().fill(statusColor).frame(width: 7, height: 7)
            Text(statusText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(secondaryColor)
        }
    }

    // MARK: Tiles

    private var dictateTile: some View {
        Button {
            closePopover()
            if needsSetup {
                OnboardingWindow.shared.show()
            } else {
                controller.toggle()
            }
        } label: {
            tileLabel(
                icon: controller.state == .listening ? "stop.fill" : "mic.fill",
                iconColor: Theme.ink,
                title: controller.state == .listening ? "Stop" : "Dictate",
                subtitle: needsSetup ? "finish setup" : "double-tap \(settings.triggerKey.symbol)"
            )
            .foregroundStyle(Theme.ink)
        }
        .buttonStyle(.plain)
        .modifier(TileGlass(tint: Theme.butter, reduceTransparency: reduceTransparency))
        .disabled(controller.state == .processing || controller.state == .inserting)
    }

    @ViewBuilder
    private var noteTakerTile: some View {
        let recorder = MeetingRecorder.shared
        if recorder.isRecording, recorder.startedAt != nil {
            // While a meeting records: timer and Stop.
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(Theme.recordRed).frame(width: 8, height: 8)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(MeetingFormat.clock(recorder.elapsed(at: context.date)))
                            .font(.system(size: 14, weight: .bold))
                            .monospacedDigit()
                    }
                }
                Button {
                    closePopover()
                    Task { await MeetingStore.shared.stopAndSave() }
                } label: {
                    Text("Stop")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(Theme.ink, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            .padding(12)
            .modifier(TileGlass(tint: nil, reduceTransparency: reduceTransparency))
        } else {
            Button {
                closePopover()
                recorder.begin()
            } label: {
                tileLabel(
                    icon: "circle.fill",
                    iconColor: Theme.recordRed,
                    title: "Note taker",
                    subtitle: recorder.isActive ? "finish setup" : "start a meeting"
                )
            }
            .buttonStyle(.plain)
            .modifier(TileGlass(tint: nil, reduceTransparency: reduceTransparency))
        }
    }

    private func tileLabel(icon: String, iconColor: Color, title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(iconColor)
                Text(title)
                    .font(.system(size: 14, weight: .bold))
            }
            Text(subtitle)
                .font(.system(size: 11))
                .opacity(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .padding(12)
        .contentShape(Rectangle())
    }

    // MARK: Last dictation

    private func lastRow(_ text: String) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 24, height: 24)
                    .background(Theme.butter, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Copy")
            .accessibilityLabel("Copy last dictation")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .modifier(TileGlass(tint: nil, reduceTransparency: reduceTransparency))
    }

    // MARK: Menu

    private var menuRows: some View {
        VStack(spacing: 2) {
            menuRow("Open \(Theme.appName)", shortcut: "⌘O") {
                closePopover()
                MainWindow.shared.show(.home)
            }
            .keyboardShortcut("o", modifiers: .command)

            menuRow("Paste last dictation", shortcut: "⌃⌘V") {
                closePopover()
                Task {
                    // Give focus a moment to return to the app the user was in.
                    try? await Task.sleep(for: .milliseconds(150))
                    controller.pasteLastDictation()
                }
            }
            .keyboardShortcut("v", modifiers: [.control, .command])
            .disabled(!controller.hasLastDictation)

            menuRow("Settings…", shortcut: "⌘,") {
                closePopover()
                MainWindow.shared.show(.settings)
            }
            .keyboardShortcut(",", modifiers: .command)

            menuRow("Quit", shortcut: "⌘Q") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    private func menuRow(_ title: String, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(shortcut).foregroundStyle(secondaryColor)
            }
            .font(.system(size: 13))
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: State

    /// Close the popover and hand focus back, so a paste lands in the user's app.
    private func closePopover() {
        close()
    }

    private var needsSetup: Bool {
        !permissions.allGranted || !settings.onboardingDone
    }

    private var statusText: String {
        if needsSetup { return "Needs setup" }
        switch controller.state {
        case .idle: return "Ready"
        case .listening: return "Listening"
        case .processing, .inserting: return "Tidying"
        }
    }

    private var statusColor: Color {
        if needsSetup { return Theme.amber }
        return controller.state == .listening ? Theme.recordRed : Theme.green
    }
}

/// A tile: interactive glass (yellow-tinted for Dictate), or a solid fill with Reduce Transparency.
private struct TileGlass: ViewModifier {
    let tint: Color?
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(tint ?? .white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else if let tint {
            content.glassEffect(.regular.tint(tint.opacity(0.8)).interactive(), in: .rect(cornerRadius: 14))
        } else {
            content.glassEffect(.regular.interactive(), in: .rect(cornerRadius: 14))
        }
    }
}
