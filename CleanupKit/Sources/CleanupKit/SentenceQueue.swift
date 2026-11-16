/// Cleans phrases in order while the user is still talking.
///
/// Every phrase gets the rule pass straight away, so there is always a usable result. Phrases
/// that need it go to the model one at a time; a timeout, error or guard rejection simply
/// leaves the rule output in place. Order never changes.
public actor SentenceQueue {
    public struct Config: Sendable {
        public var mode: CleanupMode
        public var context: ContextMode
        public var allowlist: [String]
        public var dictionary: [Replacement]
        public var aiTimeout: Duration

        public init(
            mode: CleanupMode = .smart,
            context: ContextMode = .standard,
            allowlist: [String] = RepeatRule.defaultAllowlist,
            dictionary: [Replacement] = [],
            aiTimeout: Duration = .milliseconds(800)
        ) {
            self.mode = mode
            self.context = context
            self.allowlist = allowlist
            self.dictionary = dictionary
            self.aiTimeout = aiTimeout
        }
    }

    private struct Entry {
        var rule: RuleCleaner.Result
        var segment: Segment
        var continuesSentence: Bool
    }

    private let config: Config
    private let ai: (any SentenceAICleaner)?
    private var entries: [Entry] = []
    private var pending: [Int] = []
    private var worker: Task<Void, Never>?
    private var cancelled = false

    /// Why model results were turned down, for debug builds. Never contains transcript text.
    public private(set) var rejections: [String] = []

    public init(config: Config, ai: (any SentenceAICleaner)? = nil) {
        self.config = config
        self.ai = ai
    }

    /// Adds the next final phrase from the transcription stream.
    public func enqueue(_ phrase: String) {
        guard !cancelled, phrase.contains(where: { !$0.isWhitespace }) else { return }

        let continues = entries.last.map { !Self.endsSentence($0.rule.text) } ?? false
        let options = RuleCleaner.Options(
            mode: config.mode,
            context: config.context,
            allowlist: config.allowlist,
            dictionary: config.dictionary,
            capitaliseStart: !continues,
            addFinalStop: false   // the assembler adds it once, at the very end
        )
        let rule = RuleCleaner.clean(phrase, options: options)
        let segment = Segment(
            body: .plain(rule.text),
            dropsPrevious: rule.dropsPrevious,
            attachesToPrevious: rule.attachesToPrevious
        )
        entries.append(Entry(rule: rule, segment: segment, continuesSentence: continues))

        if ai != nil, shouldCallAI(rule) {
            pending.append(entries.count - 1)
            if worker == nil {
                worker = Task { await self.drain() }
            }
        }
    }

    /// Waits for the model work still in flight (up to `maxWait`), then returns the joined text.
    /// Anything not finished in time keeps its rule output.
    public func finish(maxWait: Duration = .milliseconds(1500)) async -> String {
        if let worker {
            let timer = Task {
                try? await Task.sleep(for: maxWait)
                worker.cancel()
            }
            await worker.value
            timer.cancel()
        }
        guard !cancelled else { return "" }
        return Assembler.assemble(entries.map(\.segment), context: config.context, mode: config.mode)
    }

    /// Esc: drop everything.
    public func cancel() {
        cancelled = true
        worker?.cancel()
        entries = []
        pending = []
    }

    // MARK: Model pass

    /// Smart mode, outside code, and only when the rules flagged something they left alone.
    private func shouldCallAI(_ rule: RuleCleaner.Result) -> Bool {
        config.mode == .smart && config.context != .code && rule.needsAI
    }

    private func drain() async {
        while !Task.isCancelled, !pending.isEmpty {
            let index = pending.removeFirst()
            let entry = entries[index]
            let previous = index > 0 ? entries[index - 1].segment.flatText : nil

            let output = await runAI(sentence: entry.rule.text, previous: previous)
            guard !Task.isCancelled, !cancelled, index < entries.count else { break }
            if let output, let segment = accept(output, for: entry) {
                entries[index].segment = segment
            }
        }
        worker = nil
    }

    /// Returns nil on timeout or error. Waits for the cancelled request to wind down, because
    /// one model session can only serve one request at a time.
    private func runAI(sentence: String, previous: String?) async -> AIOutput? {
        guard let ai else { return nil }
        let timeout = config.aiTimeout
        return await withTaskGroup(of: AIOutput?.self) { group in
            group.addTask { try? await ai.clean(sentence: sentence, previous: previous) }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func accept(_ output: AIOutput, for entry: Entry) -> Segment? {
        let isList = output.kind != .plain && !output.items.isEmpty
        let flat = isList ? ([output.text] + output.items).joined(separator: " ") : output.text
        if let rejection = OutputGuard.check(
            input: entry.rule.text,
            output: flat,
            hadCue: entry.rule.hadCue,
            outputIsList: isList
        ) {
            rejections.append(rejection.rawValue)
            return nil
        }

        let body: Segment.Body
        if isList {
            body = .list(numbered: output.kind == .numberedList, intro: trimmed(output.text), items: output.items.map(trimmed))
        } else {
            body = .plain(fitted(trimmed(output.text), to: entry))
        }
        return Segment(body: body, dropsPrevious: entry.rule.dropsPrevious)
    }

    /// Keeps the model from closing or re-opening a sentence the transcriber left open.
    private func fitted(_ text: String, to entry: Entry) -> String {
        var result = text
        if !Self.endsSentence(entry.rule.text), result.last == "." {
            result.removeLast()
        }
        if entry.continuesSentence, let ruleFirst = entry.rule.text.first, ruleFirst.isLowercase,
           let first = result.first, first.isUppercase, first.lowercased() == String(ruleFirst) {
            result = first.lowercased() + result.dropFirst()
        }
        return result
    }

    private func trimmed(_ text: String) -> String {
        var characters = Substring(text)
        while let first = characters.first, first.isWhitespace { characters.removeFirst() }
        while let last = characters.last, last.isWhitespace { characters.removeLast() }
        return String(characters)
    }

    private static func endsSentence(_ text: String) -> Bool {
        guard let last = text.last(where: { $0 != " " && $0 != "\"" && $0 != "”" && $0 != ")" }) else { return true }
        return Token.terminals.contains(last) || last.isNewline
    }
}
