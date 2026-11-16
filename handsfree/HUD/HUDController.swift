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
    case processing
    case inserted
    case notice(String)
    case error(String, HUDAction?)
}

@Observable
final class HUDModel {
    static let barCount = 7

    var state: HUDState = .hidden
    var transcript = ""
    var levels = [Float](repeating: 0, count: HUDModel.barCount)
    var startedAt = Date()
    var triggerSymbol = "⌥"
    var onAction: ((HUDAction) -> Void)?
}

/// Owns the floating pill. The panel never takes focus, so the cursor stays in the user's app.
final class HUDController {
    let model = HUDModel()

    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?
    private static let panelSize = NSSize(width: 640, height: 120)

    func showListening(triggerSymbol: String) {
        model.transcript = ""
        model.levels = [Float](repeating: 0, count: HUDModel.barCount)
        model.startedAt = Date()
        model.triggerSymbol = triggerSymbol
        present(.listening)
    }

    func showProcessing() {
        present(.processing)
    }

    func showInserted() {
        present(.inserted, hideAfter: 1)
    }

    func showNotice(_ message: String) {
        present(.notice(message), hideAfter: 1.8)
    }

    func showError(_ message: String, action: HUDAction? = nil) {
        present(.error(message, action), hideAfter: 6)
    }

    func hide() {
        hideTask?.cancel()
        model.state = .hidden
        panel?.orderOut(nil)
    }

    func pushLevel(_ level: Float) {
        guard model.state == .listening else { return }
        model.levels.removeFirst()
        model.levels.append(level)
    }

    private func present(_ state: HUDState, hideAfter seconds: Double? = nil) {
        hideTask?.cancel()
        model.state = state
        let panel = panel ?? makePanel()
        self.panel = panel

        // Only the error pill has a button; everything else lets clicks through.
        if case .error(_, .some) = state {
            panel.ignoresMouseEvents = false
        } else {
            panel.ignoresMouseEvents = true
        }
        position(panel)
        panel.orderFrontRegardless()

        if let seconds {
            hideTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                self?.hide()
            }
        }
    }

    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let origin = NSPoint(x: visible.midX - Self.panelSize.width / 2, y: visible.minY + 16)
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
        panel.contentView = NSHostingView(rootView: HUDView(model: model))
        return panel
    }
}

private final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
