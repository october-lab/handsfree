/// Checks a model result against the rule output it started from. If the model dropped
/// something that matters or made things up, the rule output is used instead.
public enum OutputGuard {
    public enum Rejection: String, Sendable {
        case empty
        /// A number, link, mention or name went missing.
        case droppedProtected
        /// Content words appeared that the speaker never said.
        case addedWords
        case lengthChanged
    }

    private static let listMarkers: Set<String> = [
        "first", "firstly", "second", "secondly", "third", "thirdly", "number", "point", "step", "bullet",
    ]

    /// - Parameters:
    ///   - input: the rule-cleaned sentence given to the model.
    ///   - output: the model's text (list items joined with spaces).
    ///   - hadCue: a correction cue was present, so a shorter result is expected.
    public static func check(input: String, output: String, hadCue: Bool, outputIsList: Bool = false) -> Rejection? {
        let inputTokens = Token.tokenize(input).filter(\.isWord)
        let outputTokens = Token.tokenize(output).filter(\.isWord)
        guard !outputTokens.isEmpty else { return .empty }

        let outputWords = Set(outputTokens.map { normalize($0.core) })
        let inputWords = Set(inputTokens.map { normalize($0.core) })

        for protected in protectedWords(in: inputTokens, outputIsList: outputIsList)
        where !outputWords.contains(protected) && !outputWords.contains(otherNumberForm(protected) ?? protected) {
            return .droppedProtected
        }

        // A recognition slip may be swapped for the similar-sounding word that was meant.
        // New numbers and new names are never allowed.
        let dropped = inputWords.subtracting(outputWords)
        let added = outputWords.subtracting(inputWords).filter { word in
            guard !word.isEmpty, !Lexicon.functionWords.contains(word), !AITriggers.ordinals.contains(word) else {
                return false
            }
            // "3" written as "three" (or the reverse) is the same number, not a new one.
            if let other = otherNumberForm(word), inputWords.contains(other) { return false }
            if Lexicon.hasDigit(word) { return true }
            return !dropped.contains { soundsAlike($0, word) }
        }
        if !added.isEmpty || addsName(outputTokens, inputWords: inputWords) {
            return .addedWords
        }

        if !outputIsList {
            let before = Double(inputTokens.count)
            let after = Double(outputTokens.count)
            if abs(after - before) > before * (hadCue ? 0.6 : 0.4) {
                return .lengthChanged
            }
        }
        return nil
    }

    /// Numbers, links, mentions and mid-sentence capitalised words (likely names), except
    /// those a correction cue is about to replace.
    private static func protectedWords(in tokens: [Token], outputIsList: Bool) -> [String] {
        let cues = SelfCorrectionRule.cuePositions(in: tokens)
        var protected: [String] = []
        var atSentenceStart = true

        for (index, token) in tokens.enumerated() {
            defer { atSentenceStart = token.endsSentence }
            // The word or two before a cue is what the speaker is taking back.
            if cues.contains(where: { $0 > index && $0 - index <= 3 }) { continue }

            let core = token.core
            let isName = !atSentenceStart && (core.first?.isUppercase ?? false) && token.lower != "i"
                && !token.lower.hasPrefix("i'") && !token.lower.hasPrefix("i’")
            let isNumber = Lexicon.hasDigit(core)
            guard isName || isNumber || Lexicon.isLink(core) || core.hasPrefix("@") else { continue }

            // "number 1 … number 2" becomes list numbering, which the assembler adds back.
            if outputIsList, isNumber, index > 0, listMarkers.contains(tokens[index - 1].lower) { continue }
            // "2nd" becomes the "2." of the list.
            if outputIsList, AITriggers.ordinals.contains(token.lower) { continue }
            protected.append(normalize(core))
        }
        return protected
    }

    /// A capitalised word in the middle of a sentence that the speaker never said.
    private static func addsName(_ tokens: [Token], inputWords: Set<String>) -> Bool {
        var atSentenceStart = true
        for token in tokens {
            defer { atSentenceStart = token.endsSentence }
            guard !atSentenceStart, let first = token.core.first, first.isUppercase else { continue }
            let lower = token.lower
            if lower == "i" || lower.hasPrefix("i'") || lower.hasPrefix("i’") { continue }
            if !inputWords.contains(normalize(token.core)) { return true }
        }
        return false
    }

    /// "3" ↔ "three", for numbers small enough to be written either way.
    private static func otherNumberForm(_ word: String) -> String? {
        if let value = NumberParser.small[word] { return String(value) }
        if let value = Int(word) { return NumberParser.small.first { $0.value == value }?.key }
        return nil
    }

    /// Close enough in spelling to be the same spoken word misheard ("coma" / "comma").
    static func soundsAlike(_ a: String, _ b: String) -> Bool {
        let shorter = min(a.count, b.count)
        guard shorter >= 2 else { return false }
        if editDistance(a, b) <= max(1, shorter / 3) { return true }
        return shorter >= 4 && a.prefix(2) == b.prefix(2) && abs(a.count - b.count) <= 3
    }

    private static func editDistance(_ first: String, _ second: String) -> Int {
        let a = Array(first), b = Array(second)
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...b.count {
                let above = row[j]
                row[j] = min(above + 1, row[j - 1] + 1, diagonal + (a[i - 1] == b[j - 1] ? 0 : 1))
                diagonal = above
            }
        }
        return row[b.count]
    }

    private static func normalize(_ word: String) -> String {
        word.lowercased().filter { $0 != "'" && $0 != "’" }
    }
}
