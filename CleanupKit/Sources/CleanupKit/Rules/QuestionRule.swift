/// A sentence that opens like a question ("can we…", "do you…") ends with a question mark.
/// Word order is never touched.
struct QuestionRule {
    private static let openers: Set<String> = [
        "can", "could", "should", "will", "would", "do", "does", "is", "are",
    ]
    private static let subjects: Set<String> = ["we", "you", "i", "it"]
    private static let leaders: Set<String> = ["so", "and", "but", "okay", "ok"]
    private static let minimumWords = 3

    func apply(_ tokens: inout [Token]) {
        var start = 0
        while start < tokens.count {
            var end = start
            while end < tokens.count, tokens[end].isWord, !tokens[end].endsSentence {
                end += 1
            }
            let last = end < tokens.count && tokens[end].isWord ? end : end - 1
            if last - start + 1 >= Self.minimumWords, opensQuestion(tokens, at: start),
               !tokens[last].trail.contains("!"), !tokens[last].trail.contains("?") {
                tokens[last].setPunctuation("?")
            }
            start = end + 1
        }
    }

    private func opensQuestion(_ tokens: [Token], at start: Int) -> Bool {
        var index = start
        if Self.leaders.contains(tokens[index].lower), tokens[index].trail.isEmpty {
            index += 1
        }
        guard index + 1 < tokens.count, tokens[index].trail.isEmpty, tokens[index + 1].isWord else { return false }
        let opener = tokens[index].lower
        let subject = tokens[index + 1].lower
        // "do it now" is an instruction.
        if opener == "do", subject == "it" { return false }
        return Self.openers.contains(opener) && Self.subjects.contains(subject)
    }
}
