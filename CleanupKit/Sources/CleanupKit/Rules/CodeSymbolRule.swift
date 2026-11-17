/// Code mode only: spoken symbols become characters.
///
/// "open paren" `(`, "close paren" `)`, "dot" `.`, "equals" `=`, "underscore" `_`,
/// "camel case user name" → `userName`, "snake case user name" → `user_name`.
struct CodeSymbolRule {
    private static let caseStoppers: Set<String> = [
        "dot", "equals", "underscore", "open", "close", "camel", "snake", "comma", "colon",
    ]

    func apply(_ tokens: inout [Token]) {
        var output: [Token] = []
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            let next = index + 1 < tokens.count ? tokens[index + 1].lower : nil

            if token.isWord, next == "case", token.lower == "camel" || token.lower == "snake" {
                let (identifier, consumed) = Self.identifier(from: tokens, start: index + 2, camel: token.lower == "camel")
                if let identifier {
                    output.append(identifier)
                    index += 2 + consumed
                    continue
                }
            }
            if token.isWord, next == "paren", token.lower == "open" || token.lower == "close" {
                let isOpen = token.lower == "open"
                // "foo(" hugs the name before it, but "= (" keeps its space.
                let afterOperator = output.last?.core == "="
                output.append(Token(
                    core: isOpen ? "(" : ")",
                    trail: tokens[index + 1].trail,
                    glueLeft: !(isOpen && afterOperator),
                    glueRight: isOpen
                ))
                index += 2
                continue
            }
            switch token.isWord ? token.lower : "" {
            case "dot":
                output.append(Token(core: ".", glueLeft: true, glueRight: true))
            case "underscore":
                output.append(Token(core: "_", glueLeft: true, glueRight: true))
            case "equals":
                output.append(Token(core: "=", trail: token.trail))
            default:
                output.append(token)
            }
            index += 1
        }
        tokens = output
    }

    /// Joins the words after "camel case" / "snake case" into one identifier.
    private static func identifier(from tokens: [Token], start: Int, camel: Bool) -> (Token?, Int) {
        var words: [String] = []
        var trail = ""
        var index = start
        while index < tokens.count, tokens[index].isWord, !caseStoppers.contains(tokens[index].lower) {
            words.append(tokens[index].lower)
            trail = tokens[index].trail
            index += 1
            if !trail.isEmpty { break }
        }
        guard !words.isEmpty else { return (nil, 0) }
        let core: String
        if camel {
            core = words[0] + words.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        } else {
            core = words.joined(separator: "_")
        }
        return (Token(core: core, trail: trail), index - start)
    }
}
