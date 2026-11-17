/// The recogniser often ends a sentence where the speaker only paused: "The meeting is on. Tuesday."
/// A full stop straight after a word that cannot end a sentence is removed.
struct DanglingStopRule {
    private static let danglers: Set<String> = [
        "a", "an", "the", "to", "of", "in", "on", "at", "for", "with", "from", "by", "and", "or", "but",
        "is", "are", "was", "were", "my", "your", "our", "their", "because", "if", "than", "into", "about",
    ]

    func apply(_ tokens: inout [Token]) {
        for index in tokens.indices.dropLast() {
            let token = tokens[index]
            guard token.isWord, token.trail == ".", Self.danglers.contains(token.lower), tokens[index + 1].isWord else {
                continue
            }
            tokens[index].trail = ""
            // The next word was only capitalised because of the false stop.
            let next = tokens[index + 1].lower
            if Lexicon.functionWords.contains(next), next != "i" {
                tokens[index + 1].core = tokens[index + 1].core.lowercased()
            }
        }
    }
}
