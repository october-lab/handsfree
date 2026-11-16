/// Small punctuation habits of written English that need no model:
/// "bye bye see you" → "Bye bye, see you", "no that's fine" → "No, that's fine",
/// "a comma separated list" → "a comma-separated list", and the comma after an email greeting.
struct PhraseRule {
    var context: ContextMode

    /// Openers that are always followed by a comma when more words come after them.
    private static let farewells: [[String]] = [["bye", "bye"], ["thank", "you"], ["thanks"], ["bye"]]
    /// Openers that take a comma only before a clause ("no, that's fine"), not before a noun ("no one").
    private static let answers: Set<String> = ["no", "yes", "yeah", "okay", "sure", "well"]
    private static let clauseStarters: Set<String> = [
        "i", "i'm", "i'll", "i've", "we", "we're", "you", "it", "it's", "that", "that's", "this", "he",
        "she", "they", "there", "let's", "thanks", "thank", "not", "please",
    ]
    private static let greetings: Set<String> = ["hi", "hello", "hey", "dear"]
    private static let compounds: [[String]] = [["comma", "separated"], ["tab", "separated"], ["space", "separated"]]

    func apply(_ tokens: inout [Token]) {
        hyphenateCompounds(&tokens)
        guard context != .chat else { return }
        var index = 0
        while index < tokens.count {
            if isSentenceStart(index, in: tokens) {
                openerComma(&tokens, at: index)
                if context == .writing {
                    greeting(&tokens, at: index)
                }
            }
            index += 1
        }
    }

    private func hyphenateCompounds(_ tokens: inout [Token]) {
        var index = 0
        while index + 1 < tokens.count {
            let pair = [tokens[index].lower, tokens[index + 1].lower]
            if Self.compounds.contains(pair), tokens[index].trail.isEmpty {
                let merged = Token(
                    core: tokens[index].core + "-" + tokens[index + 1].core,
                    lead: tokens[index].lead,
                    trail: tokens[index + 1].trail
                )
                tokens.replaceSubrange(index...(index + 1), with: [merged])
            }
            index += 1
        }
    }

    private func openerComma(_ tokens: inout [Token], at index: Int) {
        for farewell in Self.farewells {
            let end = index + farewell.count
            guard end < tokens.count, tokens[index..<end].map(\.lower) == farewell else { continue }
            // "thanks for the draft" is a sentence, not an opener.
            let next = tokens[end].lower
            if farewell.first != "bye", next == "for" || next == "to" || next == "a" { return }
            addComma(&tokens, at: end - 1)
            return
        }
        guard index + 1 < tokens.count, Self.answers.contains(tokens[index].lower),
              Self.clauseStarters.contains(tokens[index + 1].lower) else { return }
        addComma(&tokens, at: index)
    }

    /// "hi priya" on its own line → "Hi Priya," followed by a blank line.
    private func greeting(_ tokens: inout [Token], at index: Int) {
        guard Self.greetings.contains(tokens[index].lower) else { return }
        var end = index + 1
        while end < tokens.count, tokens[end].isWord, end - index <= 2 {
            end += 1
        }
        guard end > index + 1, end < tokens.count, case .lineBreak(let count) = tokens[end].kind else { return }
        for name in (index + 1)..<end {
            tokens[name].capitalize()
        }
        addComma(&tokens, at: end - 1)
        if count < 2 {
            tokens[end] = .lineBreak(2)
        }
    }

    private func addComma(_ tokens: inout [Token], at index: Int) {
        guard tokens[index].isWord, tokens[index].trail.isEmpty, index + 1 < tokens.count else { return }
        tokens[index].trail = ","
    }

    private func isSentenceStart(_ index: Int, in tokens: [Token]) -> Bool {
        guard tokens[index].isWord else { return false }
        return index == 0 || !tokens[index - 1].isWord || tokens[index - 1].endsSentence
    }
}
