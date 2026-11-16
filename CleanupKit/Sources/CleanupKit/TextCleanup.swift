/// What happened to one dictation, for the debug log. Never contains transcript text.
public struct CleanupReport: Sendable, Equatable {
    public enum AIOutcome: Sendable, Equatable {
        case skipped(String)
        case ran
        case timedOut
        case failed
        case rejected(String)
    }

    public var words = 0
    /// Why the rules thought the model could help (list markers, unresolved correction, …).
    public var reasons: [String] = []
    /// One entry per part sent to the model.
    public var outcomes: [AIOutcome] = []

    public var summary: String {
        outcomes.map { outcome in
            switch outcome {
            case .skipped(let why): "skipped (\(why))"
            case .ran: "ran"
            case .timedOut: "timed out"
            case .failed: "failed"
            case .rejected(let why): "rejected by guard (\(why))"
            }
        }.joined(separator: ", ")
    }
}

/// The whole cleanup pipeline for one dictation, run after the stop tap.
///
/// Rules always run. In Smart mode the model then gets the whole rule-cleaned text in one call
/// (split into parts only when it is very long), so it can fix punctuation, corrections and
/// lists across pauses. A timeout, error or guard rejection leaves the rule output in place.
public enum TextCleanup {
    public struct Config: Sendable {
        public var mode: CleanupMode
        public var context: ContextMode
        public var allowlist: [String]
        public var dictionary: [Replacement]
        /// Largest piece sent to the model in one call.
        public var maxWordsPerPart = 1000
        /// Below this there is nothing for the model to improve.
        public var minimumWordsForAI = 4

        public init(
            mode: CleanupMode = .smart,
            context: ContextMode = .standard,
            allowlist: [String] = RepeatRule.defaultAllowlist,
            dictionary: [Replacement] = []
        ) {
            self.mode = mode
            self.context = context
            self.allowlist = allowlist
            self.dictionary = dictionary
        }
    }

    /// 2 s plus 0.06 s per word: the model writes the text back out, so time grows with length.
    public static func timeout(words: Int) -> Duration {
        .milliseconds(2000 + 60 * words)
    }

    public static func clean(
        _ raw: String,
        config: Config,
        ai: (any TextAICleaner)?
    ) async -> (text: String, report: CleanupReport) {
        let options = RuleCleaner.Options(
            mode: config.mode,
            context: config.context,
            allowlist: config.allowlist,
            dictionary: config.dictionary,
            addFinalStop: false   // the formatter adds it once, at the very end
        )
        let rule = RuleCleaner.clean(raw, options: options)
        var report = CleanupReport(words: wordCount(rule.text), reasons: rule.reasons)

        func finish(_ text: String) -> (String, CleanupReport) {
            (FinalFormatter.format(text, context: config.context, mode: config.mode), report)
        }

        if let skip = skipReason(config: config, hasAI: ai != nil, words: report.words) {
            report.outcomes = [.skipped(skip)]
            return finish(rule.text)
        }
        guard let ai else { return finish(rule.text) }

        var cleanedParts: [String] = []
        for part in split(rule.text, maxWords: config.maxWordsPerPart) {
            let previous = cleanedParts.last.map(lastSentence)
            let known = Set(config.dictionary.flatMap { $0.replacement.lowercased().split(separator: " ").map(String.init) })
            let (text, outcomes) = await cleanPart(part, previous: previous, hadCue: rule.hadCue, ai: ai, known: known, mayHalve: true)
            cleanedParts.append(text)
            report.outcomes += outcomes
            if Task.isCancelled { break }
        }
        return finish(join(cleanedParts))
    }

    // MARK: Model pass

    private static func skipReason(config: Config, hasAI: Bool, words: Int) -> String? {
        if config.context == .code { return "code mode" }
        if config.mode != .smart { return "\(config.mode.rawValue) mode" }
        if !hasAI { return "model unavailable" }
        if words < config.minimumWordsForAI { return "too short" }
        return nil
    }

    private enum Attempt {
        case text(String)
        case overflow
        case failed
        case timedOut
    }

    /// Cleans one part. Falls back to the part's rule text on any problem.
    private static func cleanPart(
        _ part: String,
        previous: String?,
        hadCue: Bool,
        ai: any TextAICleaner,
        known: Set<String>,
        mayHalve: Bool
    ) async -> (String, [CleanupReport.AIOutcome]) {
        switch await attempt(part, previous: previous, ai: ai) {
        case .timedOut:
            return (part, [.timedOut])
        case .failed:
            return (part, [.failed])
        case .overflow:
            // The size estimate was off: try the two halves once, then give up on the model.
            let halves = split(part, maxWords: max(wordCount(part) / 2, 1))
            guard mayHalve, halves.count > 1 else { return (part, [.failed]) }
            var texts: [String] = []
            var outcomes: [CleanupReport.AIOutcome] = []
            for half in halves {
                let context = texts.last.map(lastSentence) ?? previous
                let result = await cleanPart(half, previous: context, hadCue: hadCue, ai: ai, known: known, mayHalve: false)
                texts.append(result.0)
                outcomes += result.1
            }
            return (join(texts), outcomes)
        case .text(let output):
            let isList = FinalFormatter.containsList(output)
            if let rejection = OutputGuard.check(
                input: part,
                output: FinalFormatter.strippingListMarkers(output),
                hadCue: hadCue,
                outputIsList: isList,
                knownWords: known
            ) {
                return (part, [.rejected(rejection.rawValue)])
            }
            return (output, [.ran])
        }
    }

    /// One model call with a timeout. Waits for a cancelled request to wind down, because a
    /// model session can only serve one request at a time.
    private static func attempt(_ part: String, previous: String?, ai: any TextAICleaner) async -> Attempt {
        let limit = timeout(words: wordCount(part))
        return await withTaskGroup(of: Attempt.self) { group in
            group.addTask {
                do {
                    return .text(try await ai.clean(text: part, previous: previous))
                } catch TextAIError.contextOverflow {
                    return .overflow
                } catch {
                    return .failed
                }
            }
            group.addTask {
                try? await Task.sleep(for: limit)
                return .timedOut
            }
            let first = await group.next() ?? .failed
            group.cancelAll()
            return first
        }
    }

    // MARK: Splitting and joining

    /// Splits at sentence boundaries into parts of at most `maxWords` words.
    static func split(_ text: String, maxWords: Int) -> [String] {
        let tokens = Token.tokenize(text)
        guard tokens.filter(\.isWord).count > maxWords else { return [text] }

        var parts: [[Token]] = []
        var current: [Token] = []
        var sentence: [Token] = []
        func words(_ tokens: [Token]) -> Int { tokens.filter(\.isWord).count }

        func closeSentence() {
            if !current.isEmpty, words(current) + words(sentence) > maxWords {
                parts.append(current)
                current = []
            }
            current += sentence
            sentence = []
        }
        for token in tokens {
            sentence.append(token)
            // A sentence with no punctuation at all is cut at the limit rather than sent whole.
            if token.endsSentence || !token.isWord || words(sentence) >= maxWords {
                closeSentence()
            }
        }
        closeSentence()
        if !current.isEmpty { parts.append(current) }
        return parts.map(Token.join)
    }

    private static func join(_ parts: [String]) -> String {
        var output = ""
        for part in parts where !part.isEmpty {
            if output.isEmpty || output.hasSuffix("\n") || part.hasPrefix("\n") {
                output += part
            } else {
                output += " " + part
            }
        }
        return output
    }

    private static func lastSentence(_ text: String) -> String {
        let tokens = Token.tokenize(text)
        var start = tokens.count
        while start > 0, tokens[start - 1].isWord, start == tokens.count || !tokens[start - 1].endsSentence {
            start -= 1
        }
        return Token.join(Array(tokens[start...]))
    }

    private static func wordCount(_ text: String) -> Int {
        Token.tokenize(text).filter(\.isWord).count
    }
}
