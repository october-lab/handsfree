/// The instant, deterministic cleanup step. Runs on every sentence before any model is involved.
///
/// Order: spoken commands → fillers → pause stops → repeats → self-corrections → emails and links →
/// numbers → capitals → phrase punctuation → tidy → dictionary.
public enum RuleCleaner {
    public struct Options: Sendable {
        public var mode: CleanupMode
        public var context: ContextMode
        public var allowlist: [String]
        public var dictionary: [Replacement]
        /// False when the text continues a sentence the previous phrase left open.
        public var capitaliseStart: Bool
        public var addFinalStop: Bool

        public init(
            mode: CleanupMode = .smart,
            context: ContextMode = .standard,
            allowlist: [String] = RepeatRule.defaultAllowlist,
            dictionary: [Replacement] = [],
            capitaliseStart: Bool = true,
            addFinalStop: Bool = true
        ) {
            self.mode = mode
            self.context = context
            self.allowlist = allowlist
            self.dictionary = dictionary
            self.capitaliseStart = capitaliseStart
            self.addFinalStop = addFinalStop
        }
    }

    public struct Result: Sendable, Equatable {
        public var text: String
        /// The rules found something they would not touch; the model may do better.
        public var needsAI: Bool
        public var reasons: [String]
        /// A correction cue is still in the text, so a much shorter model output is expected.
        public var hadCue = false
    }

    public static func clean(_ text: String, options: Options = Options()) -> Result {
        var tokens = Token.tokenize(text)

        SpokenCommandRule().apply(&tokens)

        if options.context == .code {
            CodeSymbolRule().apply(&tokens)
            return Result(text: Token.join(tokens), needsAI: false, reasons: ["code mode"])
        }
        if options.mode == .raw {
            return Result(text: Token.join(tokens), needsAI: false, reasons: ["raw mode"])
        }

        FillerRule().apply(&tokens)
        DanglingStopRule().apply(&tokens)
        RepeatRule(allowlist: options.allowlist).apply(&tokens)
        let correction = SelfCorrectionRule().apply(&tokens)
        WebRule().apply(&tokens)
        NumberRule().apply(&tokens)
        CapitalisationRule().apply(&tokens)
        PhraseRule(context: options.context).apply(&tokens)
        QuestionRule().apply(&tokens)

        // Chat: a short one-liner keeps the speaker's casing ("ok sounds good").
        let isChatOneLiner = options.context == .chat && tokens.count <= 12
            && !tokens.dropLast().contains { !$0.isWord || $0.endsSentence }
        TidyRule(
            capitaliseStart: options.capitaliseStart && !isChatOneLiner,
            addFinalStop: options.addFinalStop
        ).apply(&tokens)
        DictionaryRule(entries: options.dictionary).apply(&tokens)

        let reasons = AITriggers.reasons(for: tokens, unresolvedCue: correction.unresolved)
        return Result(
            text: Token.join(tokens),
            needsAI: !reasons.isEmpty,
            reasons: reasons,
            hadCue: correction.unresolved
        )
    }
}
