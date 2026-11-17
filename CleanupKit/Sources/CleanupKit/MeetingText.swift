/// Pure text helpers for meeting notes: cutting a transcript into chunks that fit the
/// on-device model, and finding the chunks that best match a question.
public enum MeetingText {
    public struct Line: Sendable {
        public var speaker: String
        /// Seconds from the start of the meeting.
        public var start: Double
        public var text: String

        public init(speaker: String, start: Double, text: String) {
            self.speaker = speaker
            self.start = start
            self.text = text
        }
    }

    /// Splits the transcript into ~5-minute chunks, each also capped in words so it fits the
    /// model's context. Each chunk reads "Me: …" / "Others: …", one line per turn.
    public static func chunks(_ lines: [Line], seconds: Double = 300, maxWords: Int = 900) -> [String] {
        var chunks: [String] = []
        var current: [String] = []
        var words = 0
        var chunkStart = lines.first?.start ?? 0

        for line in lines {
            let lineWords = wordCount(line.text)
            let isFull = line.start - chunkStart >= seconds || words + lineWords > maxWords
            if isFull, !current.isEmpty {
                chunks.append(current.joined(separator: "\n"))
                current = []
                words = 0
                chunkStart = line.start
            }
            current.append("\(line.speaker): \(clip(line.text, maxWords: maxWords))")
            words += min(lineWords, maxWords)
        }
        if !current.isEmpty {
            chunks.append(current.joined(separator: "\n"))
        }
        return chunks
    }

    /// The `count` chunks sharing the most meaningful words with the question, in meeting order.
    public static func bestChunks(_ chunks: [String], for question: String, count: Int = 3) -> [String] {
        let keywords = Set(contentWords(question))
        guard !keywords.isEmpty else { return Array(chunks.suffix(count)) }
        let scored = chunks.enumerated().map { index, chunk in
            let words = contentWords(chunk)
            let hits = words.reduce(0) { $0 + (keywords.contains($1) ? 1 : 0) }
            return (index: index, score: hits)
        }
        let top = scored.filter { $0.score > 0 }.sorted { $0.score > $1.score }.prefix(count)
        return top.map(\.index).sorted().map { chunks[$0] }
    }

    /// The first `maxWords` words of `text`.
    public static func clip(_ text: String, maxWords: Int) -> String {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count > maxWords else { return text }
        return words.prefix(maxWords).joined(separator: " ") + " …"
    }

    public static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    private static let stopWords: Set<String> = Lexicon.functionWords.union([
        "what", "who", "when", "where", "why", "how", "which", "did", "does", "said", "say", "about",
        "meeting", "anyone", "someone", "any", "was", "were", "me", "others",
    ])

    private static func contentWords(_ text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count > 2 && !stopWords.contains($0) }
            .map(stem)
    }

    /// Crude: "launches" and "launched" both match "launch".
    private static func stem(_ word: String) -> String {
        for suffix in ["ing", "ed", "es", "s"] where word.count > suffix.count + 3 && word.hasSuffix(suffix) {
            return String(word.dropLast(suffix.count))
        }
        return word
    }
}
