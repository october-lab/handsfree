/// Personal dictionary: whole-word, case-insensitive replacements. Runs after the other rules
/// and before the language model.
struct DictionaryRule {
    var entries: [Replacement]

    func apply(_ tokens: inout [Token]) {
        for entry in entries {
            let heard = Token.tokenize(entry.heard).map(\.lower)
            let replacement = entry.replacement
            guard !heard.isEmpty, !replacement.isEmpty, !replacement.allSatisfy(\.isWhitespace) else { continue }
            var index = 0
            while index + heard.count <= tokens.count {
                let slice = tokens[index..<(index + heard.count)]
                if slice.allSatisfy(\.isWord), slice.map(\.lower) == heard {
                    let merged = Token(core: replacement, lead: tokens[index].lead, trail: tokens[index + heard.count - 1].trail)
                    tokens.replaceSubrange(index..<(index + heard.count), with: [merged])
                }
                index += 1
            }
        }
    }
}

/// Decides whether a sentence is worth sending to the language model.
struct AITriggers {
    private static let softFillers: Set<String> = ["like", "basically", "literally"]
    private static let listOpeners: Set<String> = ["first", "firstly", "second", "secondly", "third", "thirdly"]

    static func reasons(for tokens: [Token], unresolvedCue: Bool) -> [String] {
        var reasons: [String] = []
        if unresolvedCue {
            reasons.append("unresolved correction cue")
        }
        let words = tokens.filter(\.isWord)
        let lowers = words.map(\.lower)

        if hasListMarkers(lowers) {
            reasons.append("list markers")
        }
        if words.count > 25, !words.dropLast().contains(where: { !$0.trail.isEmpty }) {
            reasons.append("run-on")
        }
        if hasSoftFiller(words) {
            reasons.append("soft fillers")
        }
        return reasons
    }

    private static func hasListMarkers(_ lowers: [String]) -> Bool {
        if lowers.contains("bullet") { return true }
        if lowers.filter({ listOpeners.contains($0) }).count >= 2 { return true }
        for (index, word) in lowers.enumerated() where index + 1 < lowers.count {
            if (word == "number" || word == "point") && (lowers[index + 1] == "one" || lowers[index + 1] == "1") {
                return true
            }
        }
        // "one … two … three" each opening a clause.
        let sequence = ["one", "two", "three"]
        var found = 0
        for word in lowers where found < sequence.count && word == sequence[found] {
            found += 1
        }
        return found == sequence.count
    }

    private static func hasSoftFiller(_ words: [Token]) -> Bool {
        for (index, word) in words.enumerated() {
            if word.lower == "you", index + 1 < words.count, words[index + 1].lower == "know" {
                return true
            }
            // "like" set off by commas is a filler; "I like it" is not.
            if softFillers.contains(word.lower), word.trail.contains(","), index > 0, words[index - 1].trail.contains(",") {
                return true
            }
        }
        return false
    }
}
