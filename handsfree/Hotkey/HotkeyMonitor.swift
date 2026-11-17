import AppKit
import ApplicationServices
import CoreGraphics

/// Watches the trigger key in every app with an event tap and reports taps, double-taps and Esc.
/// The tap runs on the Accessibility permission the app already needs for pasting, so no
/// separate Input Monitoring grant is required.
final class HotkeyMonitor {
    enum Event {
        case tap
        case doubleTap
        case escape
        /// ⌃⌘V: paste the last dictation again.
        case pasteLast
    }

    var onEvent: ((Event) -> Void)?
    /// Asked when ⌃⌘V is pressed. True handles it here and keeps it from the app in front.
    var shouldHandlePasteLast: (() -> Bool)?
    /// Asked on every Esc press. Returning true keeps that Esc from reaching the app in front.
    var shouldSwallowEscape: (() -> Bool)?

    private var detector = TapGestureDetector()
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retryTimer: Timer?

    private static let escapeKeyCode: Int64 = 53
    private static let vKeyCode: Int64 = 9
    /// Left/right control, shift, command and option bits in the raw flags.
    private static let deviceModifierBits: UInt64 = 0x207F
    private static let fnBit: UInt64 = 0x800000

    var isInstalled: Bool { tap != nil }

    /// Installs the tap now, or keeps retrying until Accessibility is granted.
    func start() {
        guard !install(), retryTimer == nil else { return }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.install() {
                    self.retryTimer?.invalidate()
                    self.retryTimer = nil
                }
            }
        }
    }

    func resetGesture() {
        detector.reset()
    }

    private func install() -> Bool {
        if tap != nil { return true }
        // Creating a tap without access would show the system prompt before onboarding asks.
        guard AXIsProcessTrusted() else { return false }

        let types: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }

        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: hotkeyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        runLoopSource = source
        return true
    }

    /// Returns true when the event should be dropped instead of passed on.
    fileprivate func handle(type: CGEventType, keyCode: Int64, flags: UInt64) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            detector.reset()

        case .flagsChanged:
            let settings = AppSettings.shared
            let trigger = settings.triggerKey
            guard keyCode == trigger.keyCode else {
                detector.interrupt()
                return false
            }
            detector.doubleTapWindow = settings.doubleTapWindow
            let now = ProcessInfo.processInfo.systemUptime
            if flags & trigger.flagMask != 0 {
                let others = (flags & (Self.deviceModifierBits | Self.fnBit)) & ~trigger.flagMask
                detector.triggerDown(at: now, clean: others == 0)
            } else if let gesture = detector.triggerUp(at: now) {
                onEvent?(gesture == .doubleTap ? .doubleTap : .tap)
            }

        case .keyDown:
            detector.interrupt()
            if keyCode == Self.escapeKeyCode {
                let swallow = shouldSwallowEscape?() ?? false
                onEvent?(.escape)
                return swallow
            }
            if keyCode == Self.vKeyCode, Self.isControlCommandOnly(CGEventFlags(rawValue: flags)), shouldHandlePasteLast?() == true {
                onEvent?(.pasteLast)
                return true
            }

        default:
            detector.interrupt()
        }
        return false
    }

    private static func isControlCommandOnly(_ flags: CGEventFlags) -> Bool {
        let relevant: CGEventFlags = [.maskControl, .maskCommand, .maskShift, .maskAlternate]
        return flags.intersection(relevant) == [.maskControl, .maskCommand]
    }
}

/// The tap's source is on the main run loop, so this always runs on the main thread.
private nonisolated func hotkeyTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
    let flags = event.flags.rawValue
    var swallow = false
    if let refcon {
        let address = UInt(bitPattern: refcon)
        swallow = MainActor.assumeIsolated {
            guard let pointer = UnsafeRawPointer(bitPattern: address) else { return false }
            return Unmanaged<HotkeyMonitor>.fromOpaque(pointer).takeUnretainedValue()
                .handle(type: type, keyCode: keyCode, flags: flags)
        }
    }
    return swallow ? nil : Unmanaged.passUnretained(event)
}
