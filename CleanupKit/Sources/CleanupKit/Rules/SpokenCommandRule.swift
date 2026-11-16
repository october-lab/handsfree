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
        var index = 0
        while index < tokens.count {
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

    /// True when the whole text is one punctuation command ("question mark"), returning its mark.
    static func loneMark(in tokens: [Token]) -> Character? {
        for command in commands {
            guard case .mark(let mark) = command.action, !command.ambiguous else { continue }
            if tokens.count == command.words.count, tokens.map(\.lower) == command.words {
                return mark
            }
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
