/// Reads spoken numbers ("twenty five", "five hundred", "seventeenth") out of a token list.
struct NumberParser {
    let tokens: [Token]

    static let small: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
        "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80,
        "ninety": 90,
    ]
    static let ordinals: [String: Int] = [
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8,
        "ninth": 9, "tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14,
        "fifteenth": 15, "sixteenth": 16, "seventeenth": 17, "eighteenth": 18, "nineteenth": 19,
        "twentieth": 20, "thirtieth": 30,
    ]

    struct Match {
        var value: Int
        var length: Int
    }

    func word(_ index: Int) -> String? {
        guard index >= 0, index < tokens.count, tokens[index].isWord else { return nil }
        return tokens[index].lower
    }

    /// True when the token at `index` runs straight into the next one, with no punctuation between.
    func flows(after index: Int) -> Bool {
        guard index >= 0, index + 1 < tokens.count else { return false }
        return tokens[index].isWord && tokens[index].trail.isEmpty
            && tokens[index + 1].isWord && tokens[index + 1].lead.isEmpty
    }

    /// A digit the engine already wrote ("3", "25").
    func digits(_ index: Int) -> Int? {
        guard let word = word(index), !word.isEmpty, word.count <= 9, word.allSatisfy(\.isNumber) else { return nil }
        return Int(word)
    }

    /// A single spoken or written digit, 0–9.
    func singleDigit(_ index: Int) -> Int? {
        guard let word = word(index) else { return nil }
        if let value = Self.small[word], value <= 9 { return value }
        if word.count == 1, let value = Int(word) { return value }
        return nil
    }

    /// 0–99: "seven", "fifteen", "twenty", "twenty five", or written digits.
    func belowHundred(_ index: Int) -> Match? {
        guard let word = word(index) else { return nil }
        if let value = digits(index) { return Match(value: value, length: 1) }
        if let value = Self.tens[word] {
            if flows(after: index), let unit = self.word(index + 1).flatMap({ Self.small[$0] }), (1...9).contains(unit) {
                return Match(value: value + unit, length: 2)
            }
            return Match(value: value, length: 1)
        }
        if let value = Self.small[word] { return Match(value: value, length: 1) }
        return nil
    }

    /// A whole spoken number: "five hundred", "twelve thousand", "two hundred and fifty".
    /// Stops before lakh, crore and million, which are kept as words.
    func number(_ index: Int, allowThousand: Bool = true) -> Match? {
        guard var match = belowHundred(index) else { return nil }

        var next = index + match.length
        if flows(after: next - 1), word(next) == "hundred", (1...99).contains(match.value) {
            match.value *= 100
            next += 1
            var rest = next
            if flows(after: rest - 1), word(rest) == "and", belowHundred(rest + 1) != nil {
                rest += 1
            }
            if flows(after: rest - 1), let tail = belowHundred(rest), digits(rest) == nil {
                match.value += tail.value
                next = rest + tail.length
            }
            match.length = next - index
        }
        if allowThousand, flows(after: next - 1), word(next) == "thousand", (1...999).contains(match.value) {
            match.value *= 1000
            next += 1
            if flows(after: next - 1), digits(next) == nil, let tail = number(next, allowThousand: false) {
                match.value += tail.value
                next += tail.length
            }
            match.length = next - index
        }
        return match
    }

    /// "seventeenth", "twenty first", "17th".
    func ordinal(_ index: Int) -> Match? {
        guard let word = word(index) else { return nil }
        if let value = Self.ordinals[word] { return Match(value: value, length: 1) }
        if let value = Self.tens[word], flows(after: index),
           let unit = self.word(index + 1).flatMap({ Self.ordinals[$0] }), (1...9).contains(unit) {
            return Match(value: value + unit, length: 2)
        }
        for suffix in ["st", "nd", "rd", "th"] where word.hasSuffix(suffix) {
            let head = word.dropLast(2)
            if !head.isEmpty, head.allSatisfy(\.isNumber), let value = Int(head) {
                return Match(value: value, length: 1)
            }
        }
        return nil
    }

    /// 12000 → "12,000". Four-digit numbers are left plain so years read naturally.
    static func format(_ value: Int) -> String {
        let plain = String(value)
        guard value >= 10_000 else { return plain }
        var output = ""
        for (offset, character) in plain.reversed().enumerated() {
            if offset > 0, offset % 3 == 0 { output.append(",") }
            output.append(character)
        }
        return String(output.reversed())
    }
}
