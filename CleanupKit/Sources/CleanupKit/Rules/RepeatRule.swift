/// Rule (c): collapses immediate repeats of a word or a short phrase.
///
/// "the the cat" → "the cat", "I want to I want to go" → "I want to go". Longer phrases are
/// checked first. Intentional repeats on the allowlist and repeated numbers are left alone.
public struct RepeatRule: Sendable {
    public static let defaultAllowlist: [String] = [
        "very very", "really really", "so so", "bye bye", "no no", "yes yes", "ha ha", "had had",
        "that that", "there there", "knock knock",
    ]

    var allowlist: Set<String>

    public init(allowlist: [String] = RepeatRule.defaultAllowlist) {
        self.allowlist = Set(allowlist.map { $0.lowercased() })
    }

    func apply(_ tokens: inout [Token]) {
        // Collapsing can line up a new repeat, so go round until nothing changes.
        for _ in 0..<3 {
            var changed = false
            for length in [4, 3, 2, 1] {
                changed = collapse(&tokens, length: length) || changed
            }
            if !changed { return }
        }
    }

    private func collapse(_ tokens: inout [Token], length: Int) -> Bool {
        var changed = false
        var index = 0
        while index + 2 * length <= tokens.count {
            if isRepeat(tokens, at: index, length: length) {
                let lastCopyEnd = index + 2 * length - 1
                // Keep the first copy's casing and the last copy's trailing punctuation.
                tokens[index + length - 1].trail = tokens[lastCopyEnd].trail
                tokens.removeSubrange((index + length)...lastCopyEnd)
                changed = true
            } else {
                index += 1
            }
        }
        return changed
    }

    private func isRepeat(_ tokens: [Token], at index: Int, length: Int) -> Bool {
        let first = tokens[index..<(index + length)]
        let second = tokens[(index + length)..<(index + 2 * length)]
        guard first.allSatisfy(\.isWord), second.allSatisfy(\.isWord) else { return false }

        let words = first.map(\.lower)
        guard words == second.map(\.lower) else { return false }
        guard !words.contains(where: { $0.isEmpty || Lexicon.isNumberLike($0) }) else { return false }
        // "It is what it is. It is fine" is two sentences, not a stutter.
        guard !first.contains(where: \.endsSentence) else { return false }

        let phrase = (words + words).joined(separator: " ")
        return !allowlist.contains(phrase)
    }
}
