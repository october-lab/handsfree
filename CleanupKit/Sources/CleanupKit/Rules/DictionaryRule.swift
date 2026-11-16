/// Personal dictionary: whole-word, case-insensitive replacements. Runs after the other rules
/// and before the language model.
struct DictionaryRule {
    var entries: [Replacement]

    func apply(_ tokens: inout [Token]) {
        for entry in entries {
            let replacement = entry.replacement
            // With no "heard" form, the word itself is matched so its casing is fixed ("HabitNoon").
            let spoken = entry.heard.contains(where: { !$0.isWhitespace }) ? entry.heard : replacement
            let heard = Token.tokenize(spoken).map(\.lower)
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
    static let ordinals: Set<String> = [
        "first", "firstly", "1st", "second", "secondly", "2nd", "third", "thirdly", "3rd",
        "fourth", "4th", "fifth", "5th",
    ]

    static func reasons(for tokens: [Token], unresolvedCue: Bool) -> [String] {
        var reasons: [String] = []
        if unresolvedCue {
            reasons.append("unresolved correction cue")
        }
        let words = tokens.filter(\.isWord)
        if hasListMarkers(words) {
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

    private static func hasListMarkers(_ words: [Token]) -> Bool {
        let lowers = words.map(\.lower)
        if lowers.contains("bullet") { return true }
        if lowers.filter({ ordinals.contains($0) }).count >= 2 { return true }
        for (index, word) in lowers.enumerated() where index + 1 < lowers.count {
            if (word == "number" || word == "point") && (lowers[index + 1] == "one" || lowers[index + 1] == "1") {
                return true
            }
        }
        if containsInOrder(lowers, ["one", "two", "three"]) || containsInOrder(lowers, ["1", "2", "3"]) {
            return true
        }
        // "first" on its own, followed by a comma-separated run.
        if let opener = lowers.firstIndex(where: { $0 == "first" || $0 == "1st" || $0 == "firstly" }) {
            let commas = words[opener...].filter { $0.trail.contains(",") }.count
            if commas >= 2 { return true }
        }
        return false
    }

    private static func containsInOrder(_ words: [String], _ sequence: [String]) -> Bool {
        var found = 0
        for word in words where found < sequence.count && word == sequence[found] {
            found += 1
        }
        return found == sequence.count
    }

    private static func hasSoftFiller(_ words: [Token]) -> Bool {
        for (index, word) in words.enumerated() {
            // "you know" as a filler, not the question "do you know".
            let isQuestion = index > 0 && ["do", "did", "don't", "didn't"].contains(words[index - 1].lower)
            if word.lower == "you", !isQuestion, index + 1 < words.count, words[index + 1].lower == "know" {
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
