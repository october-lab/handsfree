/// Rule (b): removes "um", "uh", "er", "erm", "hmm", "mm" as standalone words and tidies the
/// punctuation they leave behind. Meaningful words like "like" and "so" are never touched here.
struct FillerRule {
    /// Returns true when at least one filler was removed.
    @discardableResult
    func apply(_ tokens: inout [Token]) -> Bool {
        var removedAny = false
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            guard token.isWord, Self.isFiller(token.lower) else {
                index += 1
                continue
            }
            // "ready, um." → the full stop belongs to "ready".
            if let mark = token.trail.first(where: { Token.terminals.contains($0) }),
               index > 0, tokens[index - 1].isWord, !tokens[index - 1].endsSentence {
                tokens[index - 1].setPunctuation(mark)
            }
            tokens.remove(at: index)
            removedAny = true
        }
        return removedAny
    }

    static func isFiller(_ lower: String) -> Bool {
        switch lower {
        case "er", "erm", "uhm": return true
        default: break
        }
        return matches(lower, first: "u", then: "m")      // um, umm
            || matches(lower, first: "u", then: "h")      // uh, uhh
            || matches(lower, first: "h", then: "m", minimumTail: 2)   // hmm
            || (lower.count >= 2 && lower.allSatisfy { $0 == "m" })    // mm
    }

    /// One or more `first` followed by at least `minimumTail` of `then`, and nothing else.
    private static func matches(_ word: String, first: Character, then: Character, minimumTail: Int = 1) -> Bool {
        let head = word.prefix { $0 == first }
        let tail = word.dropFirst(head.count)
        return !head.isEmpty && tail.count >= minimumTail && tail.allSatisfy { $0 == then }
    }
}
