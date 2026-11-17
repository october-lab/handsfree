import CleanupKit
import Foundation
import Observation

/// Modifier keys that can act as the dictation trigger. Tapping one alone types nothing.
nonisolated enum TriggerKey: String, CaseIterable, Identifiable, Sendable {
    case rightOption, rightCommand, rightShift, fn

    var id: String { rawValue }

    /// Virtual key code reported in `flagsChanged` events.
    var keyCode: Int64 {
        switch self {
        case .rightOption: 61
        case .rightCommand: 54
        case .rightShift: 60
        case .fn: 63
        }
    }

    /// Bit in the raw event flags that is set while this exact key is held.
    var flagMask: UInt64 {
        switch self {
        case .rightOption: 0x40      // NX_DEVICERALTKEYMASK
        case .rightCommand: 0x10     // NX_DEVICERCMDKEYMASK
        case .rightShift: 0x04       // NX_DEVICERSHIFTKEYMASK
        case .fn: 0x800000           // NX_SECONDARYFNMASK
        }
    }

    var symbol: String {
        switch self {
        case .rightOption: "⌥"
        case .rightCommand: "⌘"
        case .rightShift: "⇧"
        case .fn: "fn"
        }
    }

    var label: String {
        switch self {
        case .rightOption: "Right Option ⌥"
        case .rightCommand: "Right Command ⌘"
        case .rightShift: "Right Shift ⇧"
        case .fn: "Fn / Globe"
        }
    }

    var shortLabel: String {
        switch self {
        case .rightOption: "Right ⌥"
        case .rightCommand: "Right ⌘"
        case .rightShift: "Right ⇧"
        case .fn: "Fn"
        }
    }
}

nonisolated extension CleanupMode: @retroactive Identifiable {
    public var id: String { rawValue }

    var label: String {
        switch self {
        case .smart: "Smart"
        case .light: "Light"
        case .raw: "Raw"
        }
    }

    var summary: String {
        switch self {
        case .smart: "Rules first, then the on-device model for self-corrections, lists and run-on sentences."
        case .light: "Fillers, repeated words, spoken punctuation and your dictionary. No language model."
        case .raw: "Exactly what the speech engine heard, apart from spoken commands like “new line”."
        }
    }
}

/// Which Apple recogniser to use. A debug switch for comparing accuracy.
nonisolated enum SpeechModelChoice: String, CaseIterable, Identifiable, Sendable {
    case automatic, speechTranscriber, dictationTranscriber

    var id: String { rawValue }

    var label: String {
        switch self {
        case .automatic: "Automatic"
        case .speechTranscriber: "SpeechTranscriber"
        case .dictationTranscriber: "DictationTranscriber"
        }
    }
}

nonisolated struct DictionaryEntry: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var heard: String
    var replacement: String
}

struct LastDictation {
    var text: String
    var appName: String?
    var date: Date
    var inserted: Bool
}

@Observable
final class AppSettings {
    static let shared = AppSettings()

    static let maxDurationChoices = [1, 2, 5, 10, 30]

    var triggerKey: TriggerKey {
        didSet { defaults.set(triggerKey.rawValue, forKey: Key.triggerKey) }
    }
    /// Seconds allowed between the two taps of a double-tap (0.2–0.5).
    var doubleTapWindow: Double {
        didSet { defaults.set(doubleTapWindow, forKey: Key.doubleTapWindow) }
    }
    var maxDurationMinutes: Int {
        didSet { defaults.set(maxDurationMinutes, forKey: Key.maxDuration) }
    }
    var cleanupMode: CleanupMode {
        didSet { defaults.set(cleanupMode.rawValue, forKey: Key.cleanupMode) }
    }
    var soundsEnabled: Bool {
        didSet { defaults.set(soundsEnabled, forKey: Key.sounds) }
    }
    var onboardingDone: Bool {
        didSet { defaults.set(onboardingDone, forKey: Key.onboardingDone) }
    }
    /// Save dictations so Home can list them. On by default (the user's choice); saved only on
    /// this Mac and can be turned off or cleared in Settings.
    var keepHistory: Bool {
        didSet { defaults.set(keepHistory, forKey: Key.keepHistory) }
    }
    /// Show the words in the pill while speaking. Off by default.
    var showLiveWords: Bool {
        didSet { defaults.set(showLiveWords, forKey: Key.showLiveWords) }
    }
    var speechModelChoice: SpeechModelChoice {
        didSet { defaults.set(speechModelChoice.rawValue, forKey: Key.speechModel) }
    }
    /// Repeats that are meant ("very very") and must never be collapsed.
    var repeatAllowlist: [String] {
        didSet { defaults.set(repeatAllowlist, forKey: Key.repeatAllowlist) }
    }
    var dictionary: [DictionaryEntry] {
        didSet {
            if let data = try? JSONEncoder().encode(dictionary) {
                defaults.set(data, forKey: Key.dictionary)
            }
        }
    }

    private let defaults = UserDefaults.standard

    private enum Key {
        static let triggerKey = "triggerKey"
        static let doubleTapWindow = "doubleTapWindow"
        static let maxDuration = "maxDurationMinutes"
        static let cleanupMode = "cleanupMode"
        static let sounds = "soundsEnabled"
        static let showLiveWords = "showLiveWords"
        static let keepHistory = "keepHistory"
        static let onboardingDone = "onboardingDone"
        static let dictionary = "dictionary"
        static let repeatAllowlist = "repeatAllowlist"
        static let speechModel = "speechModelChoice"
    }

    private init() {
        let d = UserDefaults.standard
        triggerKey = d.string(forKey: Key.triggerKey).flatMap(TriggerKey.init) ?? .rightOption
        let window = d.double(forKey: Key.doubleTapWindow)
        doubleTapWindow = window == 0 ? 0.3 : min(max(window, 0.2), 0.5)
        let minutes = d.integer(forKey: Key.maxDuration)
        maxDurationMinutes = minutes == 0 ? 5 : minutes
        cleanupMode = d.string(forKey: Key.cleanupMode).flatMap(CleanupMode.init) ?? .smart
        soundsEnabled = d.object(forKey: Key.sounds) as? Bool ?? true
        showLiveWords = d.bool(forKey: Key.showLiveWords)
        keepHistory = d.object(forKey: Key.keepHistory) as? Bool ?? true
        onboardingDone = d.bool(forKey: Key.onboardingDone)
        speechModelChoice = d.string(forKey: Key.speechModel).flatMap(SpeechModelChoice.init) ?? .automatic
        repeatAllowlist = d.stringArray(forKey: Key.repeatAllowlist) ?? RepeatRule.defaultAllowlist
        dictionary = d.data(forKey: Key.dictionary)
            .flatMap { try? JSONDecoder().decode([DictionaryEntry].self, from: $0) } ?? []
    }
}
