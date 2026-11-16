import Foundation

/// Turns raw trigger-key transitions into clean taps and double-taps.
///
/// A tap is a key-down then key-up of the trigger key with nothing else pressed in between
/// and a short hold. That keeps shortcuts like ⌥← and ⌥-click from counting.
nonisolated struct TapGestureDetector {
    enum Gesture: Equatable {
        case tap
        case doubleTap
    }

    /// Longest gap between the end of the first tap and the start of the second.
    var doubleTapWindow: TimeInterval = 0.3
    /// Longest hold that still counts as a tap.
    var maxHold: TimeInterval = 0.25

    private var downAt: TimeInterval?
    private var lastTapAt: TimeInterval?

    /// The trigger key went down. `clean` is false when another modifier is already held.
    mutating func triggerDown(at time: TimeInterval, clean: Bool) {
        guard clean else {
            reset()
            return
        }
        downAt = time
    }

    /// The trigger key came up. Returns the gesture this completes, if any.
    mutating func triggerUp(at time: TimeInterval) -> Gesture? {
        guard let down = downAt else { return nil }
        downAt = nil
        guard time - down <= maxHold else {
            lastTapAt = nil
            return nil
        }
        if let last = lastTapAt, down - last <= doubleTapWindow {
            lastTapAt = nil
            return .doubleTap
        }
        lastTapAt = time
        return .tap
    }

    /// Any other key, modifier or mouse button was pressed: the trigger is part of a shortcut.
    mutating func interrupt() {
        reset()
    }

    mutating func reset() {
        downAt = nil
        lastTapAt = nil
    }
}
