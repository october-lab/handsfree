import Foundation

/// A record of how one dictation was handled: settings, counts and timings only, never the words.
struct DictationLog {
    var date: Date
    var locale: String
    var speechModel: String
    var cleanupMode: String
    var contextMode: String
    var words: Int
    /// Why the rules thought the model could help.
    var reasons: [String]
    /// "ran", "timed out", "rejected by guard (…)", "skipped (…)".
    var aiOutcome: String
    var stopToReadyMilliseconds: Int

    var oneLine: String {
        let why = reasons.isEmpty ? "none" : reasons.joined(separator: ", ")
        return "locale \(locale) · \(speechModel) · \(cleanupMode)/\(contextMode) · \(words) words · "
            + "flags: \(why) · model: \(aiOutcome) · stop to ready \(stopToReadyMilliseconds) ms"
    }
}
