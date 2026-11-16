/// One cleaned phrase, ready to be joined with its neighbours.
public struct Segment: Sendable, Equatable {
    public enum Body: Sendable, Equatable {
        case plain(String)
        case list(numbered: Bool, intro: String, items: [String])
    }

    public var body: Body
    /// "scratch that" opened this phrase: remove the sentence before it.
    public var dropsPrevious: Bool
    /// The text is a punctuation mark for the sentence before it.
    public var attachesToPrevious: Bool

    public init(body: Body, dropsPrevious: Bool = false, attachesToPrevious: Bool = false) {
        self.body = body
        self.dropsPrevious = dropsPrevious
        self.attachesToPrevious = attachesToPrevious
    }

    /// The segment as one line of text, for use as context.
    public var flatText: String {
        switch body {
        case .plain(let text): text
        case .list(_, let intro, let items): ([intro] + items).filter { !$0.isEmpty }.joined(separator: " ")
        }
    }
}

/// Joins cleaned segments, in order, into the final text.
public enum Assembler {
    private static let chatShortSentenceWords = 12

    public static func assemble(_ segments: [Segment], context: ContextMode, mode: CleanupMode = .smart) -> String {
        var output = ""
        var listCount = 0          // items so far in the list currently being written
        var listIsNumbered = false

        for segment in segments {
            if segment.dropsPrevious {
                output = droppingLastSentence(output)
                listCount = 0
            }
            switch segment.body {
            case .plain(let text):
                guard !text.isEmpty else { continue }
                if segment.attachesToPrevious {
                    attach(text, to: &output)
                } else {
                    append(text, to: &output, afterList: listCount > 0)
                }
                listCount = 0

            case .list(let numbered, let intro, let items):
                let continuesList = listCount > 0 && listIsNumbered == numbered && intro.isEmpty
                if !continuesList {
                    if !intro.isEmpty {
                        append(intro, to: &output, afterList: listCount > 0)
                    }
                    listCount = 0
                    listIsNumbered = numbered
                }
                let bullet = context == .writing ? "- " : "• "
                for item in items where !item.isEmpty {
                    listCount += 1
                    if !output.isEmpty, !output.hasSuffix("\n") {
                        output += "\n"
                    }
                    output += (numbered ? "\(listCount). " : bullet) + item
                }
            }
        }

        let polish = context != .code && mode != .raw
        if polish, listCount == 0 {
            output = withFinalStop(output, context: context)
        }
        return trimmingSpaces(output)
    }

    // MARK: Joining

    private static func append(_ text: String, to output: inout String, afterList: Bool) {
        if output.isEmpty || output.hasSuffix("\n") || text.hasPrefix("\n") {
            output += text
        } else if afterList {
            output += "\n" + text
        } else {
            output += " " + text
        }
    }

    /// "?" on its own replaces whatever ended the sentence before it.
    private static func attach(_ mark: String, to output: inout String) {
        while let last = output.last, Token.separators.contains(last) || last == " " {
            output.removeLast()
        }
        output += mark
    }

    private static func droppingLastSentence(_ text: String) -> String {
        var characters = Array(text)
        while let last = characters.last, last.isWhitespace || Token.terminals.contains(last) {
            characters.removeLast()
        }
        while let last = characters.last, !Token.terminals.contains(last), !last.isNewline {
            characters.removeLast()
        }
        return String(characters)
    }

    // MARK: Final format

    private static func withFinalStop(_ text: String, context: ContextMode) -> String {
        var output = trimmingSpaces(text)
        guard let last = output.last, !last.isNewline else { return output }

        if context == .chat {
            // Chat: a single short sentence reads better without the full stop.
            let body = output.dropLast()
            let isSingleSentence = !body.contains { Token.terminals.contains($0) || $0.isNewline }
            let words = output.split(separator: " ").count
            if last == ".", isSingleSentence, words <= chatShortSentenceWords {
                output.removeLast()
            }
            return output
        }
        if last.isLetter || last.isNumber {
            output.append(".")
        } else if last == "," {
            output.removeLast()
            output.append(".")
        }
        return output
    }

    private static func trimmingSpaces(_ text: String) -> String {
        var characters = Substring(text)
        while characters.first == " " { characters.removeFirst() }
        while characters.last == " " { characters.removeLast() }
        return String(characters)
    }
}
