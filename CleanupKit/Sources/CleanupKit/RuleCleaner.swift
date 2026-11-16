/// The instant, deterministic cleanup step. Runs on every sentence before any model is involved.
///
/// Order: spoken commands → fillers → repeats → self-corrections → tidy → dictionary.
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
        /// "scratch that" opened this text: the sentence before it should be dropped.
        public var dropsPrevious = false
        /// A correction cue is still in the text, so a much shorter model output is expected.
        public var hadCue = false
        /// The text is just a punctuation mark to attach to the sentence before it.
        public var attachesToPrevious = false
    }

    public static func clean(_ text: String, options: Options = Options()) -> Result {
        var tokens = Token.tokenize(text)

        // A phrase that is only "question mark" punctuates the sentence before it.
        if let mark = SpokenCommandRule.loneMark(in: tokens) {
            return Result(text: String(mark), needsAI: false, reasons: ["lone command"], attachesToPrevious: true)
        }

        SpokenCommandRule().apply(&tokens)

        if options.context == .code {
            CodeSymbolRule().apply(&tokens)
            return Result(text: Token.join(tokens), needsAI: false, reasons: ["code mode"])
        }
        if options.mode == .raw {
            return Result(text: Token.join(tokens), needsAI: false, reasons: ["raw mode"])
        }

        FillerRule().apply(&tokens)
        RepeatRule(allowlist: options.allowlist).apply(&tokens)
        let correction = SelfCorrectionRule().apply(&tokens)
        TidyRule(capitaliseStart: options.capitaliseStart, addFinalStop: options.addFinalStop).apply(&tokens)
        DictionaryRule(entries: options.dictionary).apply(&tokens)

        let reasons = AITriggers.reasons(for: tokens, unresolvedCue: correction.unresolved)
        return Result(
            text: Token.join(tokens),
            needsAI: !reasons.isEmpty,
            reasons: reasons,
            dropsPrevious: correction.dropsPrevious,
            hadCue: correction.unresolved
        )
    }
}
