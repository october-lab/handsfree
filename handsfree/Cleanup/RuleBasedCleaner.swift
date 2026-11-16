import Foundation

/// Fast, deterministic cleanup that never needs a model: filler removal, stutter repeats,
/// spacing, and the personal dictionary.
nonisolated enum RuleBasedCleaner {
    private static let filler = #"(?:um+|uh+|uhm+|erm+|er|hmm+)"#
    private static let stutterWords = "the|a|an|to|of|and|i|we|it|is|in|on|for|so|but|my"

    static func clean(_ text: String, dictionary: [DictionaryEntry] = []) -> String {
        var result = text

        // A filler that opens a sentence: drop it and re-capitalise what follows.
        result = replace(#"(?i)(^|[.!?]\s+)"# + filler + #"\b[,.…]*\s*(\w)?"#, in: result) { match, source in
            let lead = source.substring(with: match.range(at: 1))
            let nextRange = match.range(at: 2)
            let next = nextRange.location == NSNotFound ? "" : source.substring(with: nextRange).uppercased()
            return lead + next
        }
        // A filler set off by commas on both sides takes both commas with it.
        result = replace(#"(?i),\s*"# + filler + #"\s*,"#, in: result) { _, _ in "" }
        // Fillers anywhere else, along with the comma that usually trails them.
        result = replace(#"(?i)(?<![\w'])"# + filler + #"(?![\w'])[,…]?"#, in: result) { _, _ in "" }
        // "the the" style repeats of short function words.
        result = replace(#"(?i)\b("# + stutterWords + #")(?:\s+\1\b)+"#, in: result) { match, source in
            source.substring(with: match.range(at: 1))
        }

        result = tidySpacing(result)
        result = applyDictionary(dictionary, to: result)
        return capitaliseFirst(result)
    }

    static func applyDictionary(_ dictionary: [DictionaryEntry], to text: String) -> String {
        var result = text
        for entry in dictionary {
            let heard = entry.heard.trimmingCharacters(in: .whitespaces)
            let replacement = entry.replacement.trimmingCharacters(in: .whitespaces)
            guard !heard.isEmpty, !replacement.isEmpty else { continue }
            let pattern = #"(?i)(?<![\w])"# + NSRegularExpression.escapedPattern(for: heard) + #"(?![\w])"#
            result = replace(pattern, in: result) { _, _ in replacement }
        }
        return result
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    /// Lowercased words with punctuation stripped, for comparing two versions of a text.
    static func normalizedWords(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" })
            .map(String.init)
    }

    private static func tidySpacing(_ text: String) -> String {
        var result = replace(#"[ \t]{2,}"#, in: text) { _, _ in " " }
        result = replace(#"\s+([,.!?;:])"#, in: result) { match, source in
            source.substring(with: match.range(at: 1))
        }
        result = replace(#"^[,;:\s]+"#, in: result) { _, _ in "" }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func capitaliseFirst(_ text: String) -> String {
        guard let first = text.first, first.isLowercase else { return text }
        return first.uppercased() + text.dropFirst()
    }

    private static func replace(
        _ pattern: String,
        in text: String,
        with transform: (NSTextCheckingResult, NSString) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let source = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return text }
        var output = ""
        var cursor = 0
        for match in matches {
            output += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            output += transform(match, source)
            cursor = match.range.location + match.range.length
        }
        output += source.substring(from: cursor)
        return output
    }
}
