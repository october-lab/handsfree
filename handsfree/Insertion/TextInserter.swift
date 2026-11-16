import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics

enum InsertResult {
    case inserted
    /// Pasting wasn't possible, so the text was left on the clipboard.
    case copiedOnly(CopyReason)

    enum CopyReason {
        case noAccessibility
        case secureField
    }
}

/// Puts text at the cursor of the frontmost app: save the clipboard, paste with ⌘V, restore.
final class TextInserter {
    /// Tells clipboard managers not to record the temporary contents.
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    private static let restoreDelay: Duration = .milliseconds(300)

    func insert(_ text: String) async -> InsertResult {
        let pasteboard = NSPasteboard.general

        guard AXIsProcessTrusted() else {
            copy(text, to: pasteboard)
            return .copiedOnly(.noAccessibility)
        }
        // Password fields turn on secure input, which blocks synthetic keystrokes.
        guard !IsSecureEventInputEnabled() else {
            copy(text, to: pasteboard)
            return .copiedOnly(.secureField)
        }

        let saved = snapshot(pasteboard)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: Self.transientType)
        let ourChange = pasteboard.changeCount

        postPaste()

        try? await Task.sleep(for: Self.restoreDelay)
        // Leave the clipboard alone if something else has written to it in the meantime.
        if pasteboard.changeCount == ourChange {
            restore(saved, to: pasteboard)
        }
        return .inserted
    }

    func copy(_ text: String, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func postPaste() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private func snapshot(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            var contents: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    contents[type] = data
                }
            }
            return contents
        }
    }

    private func restore(_ saved: [[NSPasteboard.PasteboardType: Data]], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let items = saved.filter { !$0.isEmpty }.map { contents in
            let item = NSPasteboardItem()
            for (type, data) in contents {
                item.setData(data, forType: type)
            }
            return item
        }
        if !items.isEmpty {
            pasteboard.writeObjects(items)
        }
    }
}
