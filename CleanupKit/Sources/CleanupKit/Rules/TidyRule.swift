/// Rule (e): capitalises sentence starts and "I", and adds a final full stop when there is
/// no ending punctuation. Spacing is handled when the tokens are joined.
struct TidyRule {
    /// False when this text continues a sentence the previous phrase left open.
    var capitaliseStart = true
    var addFinalStop = true

    func apply(_ tokens: inout [Token]) {
        var atSentenceStart = capitaliseStart
        for index in tokens.indices {
            guard tokens[index].isWord else {
                atSentenceStart = true
                continue
            }
            // A bullet dash or other symbol does not use up the sentence start.
            guard tokens[index].core.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            let lower = tokens[index].lower
            if lower == "i" || lower.hasPrefix("i'") || lower.hasPrefix("i’") {
                tokens[index].capitalize()
            } else if atSentenceStart, !Lexicon.isLink(tokens[index].core) {
                tokens[index].capitalize()
            }
            atSentenceStart = tokens[index].endsSentence && !Lexicon.abbreviations.contains(lower)
        }
        if addFinalStop {
            Self.addFinalStop(&tokens)
        }
    }

    static func addFinalStop(_ tokens: inout [Token]) {
        guard let last = tokens.indices.last, tokens[last].isWord else { return }
        let trail = tokens[last].trail
        if trail.last == "," {
            tokens[last].setPunctuation(".")
        } else if !trail.contains(where: { Token.separators.contains($0) }) {
            tokens[last].trail.append(".")
        }
    }
}
