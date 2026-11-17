import AppKit
import Observation
import SwiftUI

/// The menu bar icon and its popover. A borderless, see-through panel replaces SwiftUI's
/// MenuBarExtra so the system's dark window frame doesn't show around the glass.
final class StatusBarController: NSObject, NSWindowDelegate {
    static let shared = StatusBarController()

    private var item: NSStatusItem?
    private var panel: NSPanel?
    private var outsideClickMonitor: Any?

    private static let gapBelowMenuBar: CGFloat = 6

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.setAccessibilityLabel(Theme.appName)
        self.item = item
        trackState()
    }

    @objc private func toggle() {
        if panel?.isVisible == true {
            close()
        } else {
            show()
        }
    }

    func close() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        outsideClickMonitor = nil
        panel?.orderOut(nil)
        item?.button?.highlight(false)
    }

    private func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        let hosting = NSHostingView(rootView: MenuPopoverView(close: { [weak self] in self?.close() }))
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)
        position(panel)
        // Key without activating the app, so ⌘O and friends work and focus returns to the
        // user's app the moment the panel closes.
        panel.makeKeyAndOrderFront(nil)
        item?.button?.highlight(true)

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.close()
        }
    }

    private func position(_ panel: NSPanel) {
        guard let button = item?.button, let buttonWindow = button.window else { return }
        let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let size = panel.frame.size
        var x = buttonFrame.midX - size.width / 2
        if let screen = buttonWindow.screen?.visibleFrame {
            x = min(max(x, screen.minX + 8), screen.maxX - size.width - 8)
        }
        panel.setFrameOrigin(NSPoint(x: x, y: buttonFrame.minY - size.height - Self.gapBelowMenuBar))
    }

    private func makePanel() -> NSPanel {
        let panel = MenuPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // Milky light glass with ink text, as in the design, whatever the system appearance.
        panel.appearance = NSAppearance(named: .aqua)
        panel.delegate = self
        return panel
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    // MARK: Icon

    /// Filled mic while listening.
    private func trackState() {
        let (listening, recording) = withObservationTracking {
            (SessionController.shared.state == .listening, MeetingRecorder.shared.isRecording)
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackState() }
        }
        // The app's own bars icon from Assets (MenuBarIcon), drawn as a template so it follows
        // the menu bar's light/dark look. Red while dictating or taking meeting notes.
        let image = NSImage(named: "MenuBarIcon")
            ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: Theme.appName)
        image?.size = NSSize(width: 18, height: 18)
        image?.isTemplate = true
        image?.accessibilityDescription = Theme.appName
        item?.button?.image = image
        item?.button?.contentTintColor = (listening || recording) ? NSColor(Theme.recordRed) : nil
    }
}

private final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
