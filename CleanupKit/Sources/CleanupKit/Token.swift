/// One word of a sentence with its surrounding punctuation split off, or a line break.
struct Token: Equatable {
    enum Kind: Equatable {
        case word
        case lineBreak(Int)
    }

    var kind: Kind = .word
    /// Opening punctuation such as `(` or `"`.
    var lead = ""
    var core = ""
    /// Closing punctuation such as `,` `.` `?` `)`.
    var trail = ""
    /// No space before / after this token (code symbols like `.` and `_`).
    var glueLeft = false
    var glueRight = false

    var lower: String { core.lowercased() }

    var isWord: Bool { kind == .word }

    var endsSentence: Bool {
        trail.contains { Token.terminals.contains($0) }
    }

    static let terminals: Set<Character> = [".", "?", "!"]
    static let separators: Set<Character> = [".", ",", ";", ":", "!", "?", "…"]
    private static let opening: Set<Character> = ["(", "[", "{", "\"", "'", "“", "‘"]
    private static let closing: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "}", "\"", "'", "”", "’", "…"]

    static func lineBreak(_ count: Int) -> Token {
        Token(kind: .lineBreak(count))
    }

    // MARK: Splitting and joining

    static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var word = ""
        var newlines = 0

        func flushWord() {
            guard !word.isEmpty else { return }
            tokens.append(Token(chunk: word))
            word = ""
        }
        func flushBreak() {
            guard newlines > 0 else { return }
            tokens.append(.lineBreak(newlines))
            newlines = 0
        }

        for character in text {
            if character.isNewline {
                flushWord()
                newlines += 1
            } else if character.isWhitespace {
                flushWord()
            } else {
                flushBreak()
                word.append(character)
            }
        }
        flushWord()
        flushBreak()
        return tokens
    }

    private init(kind: Kind) {
        self.kind = kind
    }

    init(core: String, lead: String = "", trail: String = "", glueLeft: Bool = false, glueRight: Bool = false) {
        self.core = core
        self.lead = lead
        self.trail = trail
        self.glueLeft = glueLeft
        self.glueRight = glueRight
    }

    private init(chunk: String) {
        guard chunk.contains(where: { $0.isLetter || $0.isNumber }) else {
            // Pure punctuation ("-", "&"): keep as an opaque word.
            core = chunk
            return
        }
        var characters = Substring(chunk)
        var trail = ""
        while let last = characters.last, Token.closing.contains(last) {
            trail.insert(last, at: trail.startIndex)
            characters.removeLast()
        }
        var lead = ""
        while let first = characters.first, Token.opening.contains(first) {
            lead.append(first)
            characters.removeFirst()
        }
        self.lead = lead
        self.core = String(characters)
        self.trail = trail
    }

    static func join(_ tokens: [Token]) -> String {
        var output = ""
        var needsSpace = false
        var previousGluesRight = false
        for token in tokens {
            switch token.kind {
            case .lineBreak(let count):
                output += String(repeating: "\n", count: count)
                needsSpace = false
                previousGluesRight = false
            case .word:
                if needsSpace, !token.glueLeft, !previousGluesRight {
                    output += " "
                }
                output += token.lead + token.core + token.trail
                needsSpace = true
                previousGluesRight = token.glueRight
            }
        }
        return output
    }

    // MARK: Helpers shared by the rules

    /// Replaces any `.,;:!?` at the end of the token with `mark`.
    mutating func setPunctuation(_ mark: Character) {
        trail.removeAll { Token.separators.contains($0) }
        trail.append(mark)
    }

    mutating func capitalize() {
        guard let first = core.first, first.isLowercase else { return }
        core = first.uppercased() + core.dropFirst()
    }
}

/// Small word classifiers the rules share.
enum Lexicon {
    static let numberWords: Set<String> = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
        "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
        "hundred", "thousand", "million",
    ]
    static let weekdays: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    ]
    static let months: Set<String> = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september",
        "october", "november", "december",
    ]
    static let meridiems: Set<String> = ["am", "pm", "a.m", "p.m"]
    static let abbreviations: Set<String> = ["e.g", "i.e", "etc", "vs", "mr", "mrs", "ms", "dr", "st"]

    static let functionWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "to", "of", "in", "on", "at", "for", "with", "by", "from",
        "as", "is", "are", "was", "were", "be", "been", "am", "it", "its", "it's", "this", "that", "these",
        "those", "i", "you", "we", "they", "he", "she", "me", "my", "your", "our", "their", "them", "us",
        "do", "does", "did", "have", "has", "had", "will", "would", "can", "could", "should", "not", "no",
        "if", "then", "than", "also", "there", "here", "up", "out", "about", "into", "just",
    ]

    static func isNumberLike(_ lower: String) -> Bool {
        hasDigit(lower) || numberWords.contains(lower)
    }

    static func hasDigit(_ text: String) -> Bool {
        text.contains { $0.isNumber }
    }

    /// "3:30", "3pm", "11am".
    static func isTime(_ lower: String) -> Bool {
        guard let first = lower.first, first.isNumber else { return false }
        if lower.hasSuffix("am") || lower.hasSuffix("pm") { return true }
        return lower.contains(":")
    }

    static func isLink(_ core: String) -> Bool {
        if core.contains("://") || core.contains("@") || core.lowercased().hasPrefix("www.") { return true }
        // "octoberapps.com/support": a dot with letters on both sides.
        guard let dot = core.firstIndex(of: "."), dot != core.startIndex else { return false }
        let after = core.index(after: dot)
        return after < core.endIndex && core[core.index(before: dot)].isLetter && core[after].isLetter
    }
}
