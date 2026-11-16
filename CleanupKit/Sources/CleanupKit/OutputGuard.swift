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
    ///   - hadCue: a correction cue was present, so a much shorter result is expected.
    public static func check(input: String, output: String, hadCue: Bool, outputIsList: Bool = false) -> Rejection? {
        let inputTokens = Token.tokenize(input).filter(\.isWord)
        let outputTokens = Token.tokenize(output).filter(\.isWord)
        guard !outputTokens.isEmpty else { return .empty }

        let outputWords = Set(outputTokens.map { normalize($0.core) })
        let inputWords = Set(inputTokens.map { normalize($0.core) })

        for protected in protectedWords(in: inputTokens, outputIsList: outputIsList)
        where !outputWords.contains(protected) {
            return .droppedProtected
        }

        let added = outputWords.subtracting(inputWords).filter { word in
            !Lexicon.functionWords.contains(word) && !word.isEmpty
        }
        if !added.isEmpty {
            return .addedWords
        }

        if !hadCue, !outputIsList {
            let before = Double(inputTokens.count)
            let after = Double(outputTokens.count)
            if abs(after - before) > before * 0.4 {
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
            protected.append(normalize(core))
        }
        return protected
    }

    private static func normalize(_ word: String) -> String {
        word.lowercased().filter { $0 != "'" && $0 != "’" }
    }
}
