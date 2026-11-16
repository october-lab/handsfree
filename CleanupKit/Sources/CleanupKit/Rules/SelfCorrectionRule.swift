/// Rule (d): simple self-corrections.
///
/// "Tuesday no wait Wednesday" → "Wednesday" when both sides are clearly the same kind of thing.
/// Anything less clear is left exactly as spoken and flagged for the language model.
struct SelfCorrectionRule {
    struct Outcome {
        var resolved = false
        var unresolved = false
        /// "scratch that" opened the text, so the sentence before it should go.
        var dropsPrevious = false
    }

    /// Longest first so "sorry I mean" wins over "I mean".
    static let cues: [[String]] = [
        ["sorry", "i", "mean"],
        ["no", "wait"],
        ["no", "sorry"],
        ["i", "mean"],
        ["actually", "no"],
        ["scratch", "that"],
        ["no", "no"],
    ]

    private enum WordKind: Equatable {
        case weekday, month, time, number, name, other
    }

    func apply(_ tokens: inout [Token]) -> Outcome {
        var outcome = Outcome()
        var index = 0
        while index < tokens.count {
            guard let cue = Self.cue(at: index, in: tokens) else {
                index += 1
                continue
            }
            let cueEnd = index + cue.count
            let sentenceStart = Self.sentenceStart(before: index, in: tokens)

            if cue == ["scratch", "that"] {
                index = scratch(&tokens, cueAt: index, cueEnd: cueEnd, sentenceStart: sentenceStart, outcome: &outcome)
                continue
            }
            if let removal = Self.replacementRange(cueAt: index, cueEnd: cueEnd, in: tokens) {
                tokens.removeSubrange(removal)
                outcome.resolved = true
                index = removal.lowerBound
                continue
            }
            // "no no" is usually emphasis and "I mean" often just opens a sentence: not corrections.
            let isCasual = cue == ["no", "no"] || (cue == ["i", "mean"] && index == sentenceStart)
            if !isCasual {
                outcome.unresolved = true
            }
            index = cueEnd
        }
        return outcome
    }

    /// Positions of every cue, for the guard.
    static func cuePositions(in tokens: [Token]) -> [Int] {
        tokens.indices.filter { cue(at: $0, in: tokens) != nil }
    }

    // MARK: Pieces

    private func scratch(
        _ tokens: inout [Token],
        cueAt index: Int,
        cueEnd: Int,
        sentenceStart: Int,
        outcome: inout Outcome
    ) -> Int {
        outcome.resolved = true
        if index > sentenceStart {
            // Mid-sentence: drop what came before it in this sentence.
            tokens.removeSubrange(sentenceStart..<cueEnd)
            return sentenceStart
        }
        if index == 0 {
            tokens.removeSubrange(0..<cueEnd)
            outcome.dropsPrevious = true
            return 0
        }
        // Opens a later sentence: drop the sentence before it.
        let previousStart = Self.sentenceStart(before: index - 1, in: tokens)
        tokens.removeSubrange(previousStart..<cueEnd)
        return previousStart
    }

    /// The tokens to delete (the wrong word and the cue) when "X cue Y" is a clear swap.
    private static func replacementRange(cueAt index: Int, cueEnd: Int, in tokens: [Token]) -> Range<Int>? {
        guard index > 0, cueEnd < tokens.count else { return nil }
        let wrong = tokens[index - 1]
        let right = tokens[cueEnd]
        guard wrong.isWord, right.isWord else { return nil }

        // "3 pm no wait 4 pm"
        if index > 1, Lexicon.meridiems.contains(wrong.lower), Lexicon.isNumberLike(tokens[index - 2].lower) {
            let hasMeridiem = cueEnd + 1 < tokens.count && Lexicon.meridiems.contains(tokens[cueEnd + 1].lower)
            return Lexicon.isNumberLike(right.lower) && hasMeridiem ? (index - 2)..<cueEnd : nil
        }

        let wrongKind = kind(of: wrong, isSentenceStart: sentenceStart(before: index - 1, in: tokens) == index - 1)
        let rightKind = kind(of: right, isSentenceStart: false)
        guard wrongKind == rightKind, wrongKind != .other else { return nil }
        return (index - 1)..<cueEnd
    }

    private static func kind(of token: Token, isSentenceStart: Bool) -> WordKind {
        let lower = token.lower
        if Lexicon.weekdays.contains(lower) { return .weekday }
        if Lexicon.months.contains(lower) { return .month }
        if Lexicon.isTime(lower) { return .time }
        if Lexicon.isNumberLike(lower) { return .number }
        if !isSentenceStart, let first = token.core.first, first.isUppercase, lower != "i" { return .name }
        return .other
    }

    private static func cue(at index: Int, in tokens: [Token]) -> [String]? {
        for cue in cues {
            let end = index + cue.count
            guard end <= tokens.count else { continue }
            let slice = tokens[index..<end]
            if slice.allSatisfy(\.isWord), slice.map(\.lower) == cue {
                return cue
            }
        }
        return nil
    }

    /// Index of the first token of the sentence that contains `index`.
    private static func sentenceStart(before index: Int, in tokens: [Token]) -> Int {
        var start = index
        while start > 0, tokens[start - 1].isWord, !tokens[start - 1].endsSentence {
            start -= 1
        }
        return start
    }
}
