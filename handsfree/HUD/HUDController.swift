import AppKit
import Observation
import SwiftUI

enum HUDAction {
    case fixAccessibility
    case openMicrophone
    case openSetup

    var label: String {
        switch self {
        case .fixAccessibility: "Fix access"
        case .openMicrophone: "Allow"
        case .openSetup: "Set up"
        }
    }
}

enum HUDState: Equatable {
    case hidden
    case listening
    /// Tidying. `long` adds the progress bar and "Paste now".
    case processing(long: Bool)
    case inserted
    case notice(String)
    /// The text is on the clipboard but could not be pasted.
    case copied(HUDAction?)
    case error(String, HUDAction?)

    var isInteractive: Bool {
        switch self {
        case .listening, .processing, .copied(.some), .error(_, .some): true
        default: false
        }
    }
}

@Observable
final class HUDModel {
    static let beadCount = 7

    var state: HUDState = .hidden
    var transcript = ""
    var showsWords = false
    /// Recent mic levels, 0–1, oldest first. One per bead.
    var levels = [Float](repeating: 0, count: HUDModel.beadCount)
    /// The speaker has paused for a moment.
    var isSilent = true
    /// When tidying started and roughly how long it should take, for the progress bar.
    var tidyStartedAt = Date()
    var tidyEstimate: TimeInterval = 1

    var onAction: ((HUDAction) -> Void)?
    var onCancel: (() -> Void)?
    var onDone: (() -> Void)?
    var onPasteNow: (() -> Void)?
}

/// Owns the floating pill under the menu bar. The panel never takes focus, so the cursor
/// stays in the user's app even when the pill is clicked.
final class HUDController {
    let model = HUDModel()

    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?
    private var smoothedLevel: Float = 0
    private var quietSince: Date?

    private static let panelSize = NSSize(width: 560, height: 76)
    private static let longTextWords = 200
    private static let silenceLevel: Float = 0.08
    private static let silenceDelay: TimeInterval = 0.7
    private static let slideDuration = 0.3

    func showListening(showsWords: Bool) {
        model.transcript = ""
        model.showsWords = showsWords
        model.levels = [Float](repeating: 0, count: HUDModel.beadCount)
        model.isSilent = true
        smoothedLevel = 0
        quietSince = Date.distantPast
        present(.listening)
    }

    /// - Parameter words: how much text is being tidied; long texts get a progress bar.
    func showProcessing(words: Int = 0) {
        model.tidyStartedAt = Date()
        model.tidyEstimate = 0.5 + Double(words) * 0.015
        present(.processing(long: words > Self.longTextWords))
    }

    func showInserted() {
        present(.inserted, hideAfter: 0.8)
    }

    func showNotice(_ message: String) {
        present(.notice(message), hideAfter: 1.8)
    }

    func showCopied(action: HUDAction? = nil) {
        present(.copied(action), hideAfter: 6)
    }

    func showError(_ message: String, action: HUDAction? = nil) {
        present(.error(message, action), hideAfter: 6)
    }

    func hide() {
        hideTask?.cancel()
        guard model.state != .hidden else { return }
        model.state = .hidden
        // Let the pill slide back up before the panel goes away.
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.slideDuration))
            guard !Task.isCancelled else { return }
            self?.panel?.orderOut(nil)
        }
    }

    func pushLevel(_ level: Float) {
        guard model.state == .listening else { return }
        smoothedLevel = smoothedLevel * 0.6 + level * 0.4
        model.levels.removeFirst()
        model.levels.append(smoothedLevel)

        if smoothedLevel >= Self.silenceLevel {
            quietSince = nil
            model.isSilent = false
        } else {
            let since = quietSince ?? Date()
            quietSince = since
            model.isSilent = Date().timeIntervalSince(since) >= Self.silenceDelay
        }
    }

    private func present(_ state: HUDState, hideAfter seconds: Double? = nil) {
        hideTask?.cancel()
        let panel = panel ?? makePanel()
        self.panel = panel

        panel.ignoresMouseEvents = !state.isInteractive
        if !panel.isVisible {
            position(panel)
        }
        panel.orderFrontRegardless()
        model.state = state

        if let seconds {
            hideTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                self?.hide()
            }
        }
    }

    /// Top-centre, just under the menu bar, on the screen the pointer is on.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let origin = NSPoint(
            x: visible.midX - Self.panelSize.width / 2,
            y: visible.maxY - Self.panelSize.height
        )
        panel.setFrame(NSRect(origin: origin, size: Self.panelSize), display: true)
    }

    private func makePanel() -> NSPanel {
        let panel = HUDPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = FirstMouseHostingView(rootView: HUDView(model: model))
        return panel
    }
}

private final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Buttons respond to the first click even though the panel is never the key window.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
