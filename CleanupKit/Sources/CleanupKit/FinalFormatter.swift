/// Last step before the text is inserted: list bullets and the closing full stop for the mode.
public enum FinalFormatter {
    private static let chatShortSentenceWords = 12
    private static let shortLineWords = 2
    private static let bulletPrefixes = ["- ", "* ", "• "]

    public static func format(_ text: String, context: ContextMode, mode: CleanupMode) -> String {
        let trimmed = trim(text)
        guard context != .code, mode != .raw, !trimmed.isEmpty else { return trimmed }

        let bullet = context == .writing ? "- " : "• "
        var lines = trimmed.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for index in lines.indices {
            if let prefix = bulletPrefixes.first(where: { lines[index].hasPrefix($0) }) {
                lines[index] = bullet + lines[index].dropFirst(prefix.count)
            }
        }
        // "first line / second line" dictated as short lines is a note, not sentences.
        let endsWithShortLine = lines.count > 1 && (lines.last?.split(separator: " ").count ?? 0) <= shortLineWords
        if let last = lines.indices.last, !isListLine(lines[last]), !endsWithShortLine {
            lines[last] = withFinalStop(lines[last], context: context, isOnlyLine: lines.count == 1)
        }
        return lines.joined(separator: "\n")
    }

    /// The text with list markers removed, so the guard compares words only.
    public static func strippingListMarkers(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in String(line.dropFirst(markerLength(String(line)))) }
            .joined(separator: "\n")
    }

    public static func containsList(_ text: String) -> Bool {
        text.split(separator: "\n").contains { isListLine(String($0)) }
    }

    private static func isListLine(_ line: String) -> Bool {
        markerLength(line) > 0
    }

    /// Length of a leading "- ", "• " or "12. " marker, or 0.
    private static func markerLength(_ line: String) -> Int {
        if let prefix = bulletPrefixes.first(where: { line.hasPrefix($0) }) {
            return prefix.count
        }
        let digits = line.prefix { $0.isNumber }
        let rest = line.dropFirst(digits.count)
        if !digits.isEmpty, digits.count <= 2, rest.hasPrefix(". ") || rest.hasPrefix(") ") {
            return digits.count + 2
        }
        return 0
    }

    private static func withFinalStop(_ line: String, context: ContextMode, isOnlyLine: Bool) -> String {
        var output = trim(line)
        guard let last = output.last else { return output }

        if context == .chat {
            // Chat: a single short sentence reads better without the full stop.
            let body = output.dropLast()
            let isSingleSentence = isOnlyLine && !body.contains { Token.terminals.contains($0) }
            if last == ".", isSingleSentence, output.split(separator: " ").count <= chatShortSentenceWords {
                output.removeLast()
            }
            return output
        }
        if last.isLetter || last.isNumber || last == "\"" || last == "”" || last == ")" || last == "%" {
            output.append(".")
        } else if last == "," {
            output.removeLast()
            output.append(".")
        }
        return output
    }

    private static func trim(_ text: String) -> String {
        var characters = Substring(text)
        while let first = characters.first, first == " " || first.isNewline { characters.removeFirst() }
        while let last = characters.last, last == " " { characters.removeLast() }
        return String(characters)
    }
}
