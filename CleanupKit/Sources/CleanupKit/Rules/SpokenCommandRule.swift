/// Rule (a): "comma", "full stop", "new line" and friends become the characters they name.
///
/// A phrase is treated as a command only when it stands alone with no article before it,
/// so "a comma separated list" and "the period of time" are left as words.
struct SpokenCommandRule {
    private enum Action {
        case mark(Character)
        case open
        case close
        case lineBreak(Int)
    }

    private struct Command {
        let words: [String]
        let action: Action
        /// Single everyday words ("period") get stricter checks than "question mark".
        var ambiguous = false
    }

    private static let commands: [Command] = [
        Command(words: ["new", "paragraph"], action: .lineBreak(2)),
        Command(words: ["new", "line"], action: .lineBreak(1)),
        Command(words: ["full", "stop"], action: .mark(".")),
        Command(words: ["question", "mark"], action: .mark("?")),
        Command(words: ["exclamation", "mark"], action: .mark("!")),
        Command(words: ["exclamation", "point"], action: .mark("!")),
        Command(words: ["open", "bracket"], action: .open),
        Command(words: ["close", "bracket"], action: .close),
        Command(words: ["comma"], action: .mark(","), ambiguous: true),
        Command(words: ["period"], action: .mark("."), ambiguous: true),
        Command(words: ["colon"], action: .mark(":"), ambiguous: true),
    ]

    private static let determiners: Set<String> = [
        "a", "an", "the", "this", "that", "each", "every", "any", "some", "one", "my", "your", "his",
        "her", "our", "their", "its", "no", "per",
    ]
    private static let nounFollowers: Set<String> = ["of", "for", "in", "when", "where", "during", "between"]

    func apply(_ tokens: inout [Token]) {
        quotes(&tokens)
        var index = 0
        while index < tokens.count {
            if let length = Self.bulletLength(at: index, in: tokens) {
                tokens.replaceSubrange(index..<(index + length), with: [Token(core: "-")])
                index += 1
                continue
            }
            guard let command = Self.command(at: index, in: tokens) else {
                index += 1
                continue
            }
            let range = index..<(index + command.words.count)
            switch command.action {
            case .mark(let mark):
                tokens.removeSubrange(range)
                tokens[index - 1].setPunctuation(mark)
            case .close:
                tokens.removeSubrange(range)
                tokens[index - 1].trail.append(")")
            case .open:
                tokens.removeSubrange(range)
                if index < tokens.count, tokens[index].isWord {
                    tokens[index].lead = "(" + tokens[index].lead
                }
            case .lineBreak(let count):
                tokens.replaceSubrange(range, with: [.lineBreak(count)])
                index += 1
            }
        }
    }

    /// "bullet point" or "bullet" opening a line starts a list item.
    private static func bulletLength(at index: Int, in tokens: [Token]) -> Int? {
        guard tokens[index].isWord, tokens[index].lower == "bullet", index == 0 || !tokens[index - 1].isWord else {
            return nil
        }
        let hasPoint = index + 1 < tokens.count && tokens[index + 1].lower == "point"
        return hasPoint ? 2 : 1
    }

    /// "quote hello end quote" → "hello". Only when both ends were spoken.
    private func quotes(_ tokens: inout [Token]) {
        var index = 0
        while index < tokens.count {
            defer { index += 1 }
            guard tokens[index].isWord, tokens[index].lower == "quote" else { continue }
            if index > 0, Self.determiners.contains(tokens[index - 1].lower) { continue }
            guard let close = Self.closingQuote(after: index, in: tokens) else { continue }

            tokens[close.start - 1].trail += "\"" + tokens[close.end - 1].trail
            tokens[index + 1].lead = "\"" + tokens[index + 1].lead
            tokens.removeSubrange(close.start..<close.end)
            tokens.remove(at: index)
        }
    }

    private static func closingQuote(after open: Int, in tokens: [Token]) -> (start: Int, end: Int)? {
        var index = open + 2
        while index < tokens.count, tokens[index].isWord {
            let word = tokens[index].lower
            if word == "unquote" { return (index, index + 1) }
            if word == "end" || word == "close", index + 1 < tokens.count, tokens[index + 1].lower == "quote" {
                return (index, index + 2)
            }
            index += 1
        }
        return nil
    }

    private static func command(at index: Int, in tokens: [Token]) -> Command? {
        for command in commands {
            let end = index + command.words.count
            guard end <= tokens.count else { continue }
            let slice = tokens[index..<end]
            guard slice.allSatisfy(\.isWord), slice.map(\.lower) == command.words else { continue }
            guard isStandalone(command, at: index, end: end, in: tokens) else { return nil }
            return command
        }
        return nil
    }

    private static func isStandalone(_ command: Command, at index: Int, end: Int, in tokens: [Token]) -> Bool {
        let previous = index > 0 ? tokens[index - 1] : nil
        if let previous, previous.isWord, determiners.contains(previous.lower) { return false }

        switch command.action {
        case .lineBreak, .open:
            break
        case .mark, .close:
            // Needs a word to attach to.
            guard let previous, previous.isWord else { return false }
        }

        if command.ambiguous {
            if index > 1, tokens[index - 2].isWord, determiners.contains(tokens[index - 2].lower) { return false }
            if end < tokens.count, nounFollowers.contains(tokens[end].lower) { return false }
        }
        return true
    }
}
