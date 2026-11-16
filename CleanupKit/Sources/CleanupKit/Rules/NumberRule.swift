/// Inverse text normalisation for numbers: spoken numbers, times, dates, money, percentages,
/// units and phone numbers become the way people write them.
///
/// One to nine stay as words unless something makes them clearly a figure (a unit, a currency,
/// a time). Ten and above become digits. Lakh and crore are kept as words.
struct NumberRule {
    private static let timePrepositions: Set<String> = [
        "at", "by", "around", "till", "until", "from", "to", "before", "after", "about",
    ]
    private static let timeFollowers: Set<String> = [
        "am", "pm", "today", "tomorrow", "tonight", "sharp", "on", "and", "or", "in",
    ]
    private static let currencies: [String: String] = [
        "rupees": "₹", "rupee": "₹", "dollars": "$", "dollar": "$", "euros": "€", "euro": "€",
        "pounds": "£", "pound": "£",
    ]
    private static let bigUnits: Set<String> = ["lakh", "lakhs", "crore", "crores", "million", "billion"]
    private static let units: Set<String> = ["km", "kg", "cm", "mm", "ml", "gb", "mb", "kb", "am", "pm"]
    /// Units and meridiems the engine spells out letter by letter: "k m", "a m".
    private static let spelledPairs: [String: String] = [
        "k m": "km", "k g": "kg", "c m": "cm", "m m": "mm", "m l": "ml", "g b": "gb", "m b": "mb",
        "a m": "am", "p m": "pm",
    ]

    private struct Replacement {
        var tokens: [Token]
        var consumed: Int
    }

    func apply(_ tokens: inout [Token]) {
        mergeSpelledUnits(&tokens)
        let parser = NumberParser(tokens: tokens)
        var output: [Token] = []
        var index = 0
        while index < tokens.count {
            let replacement = digitRun(parser, at: index)
                ?? phoneNumber(parser, at: index)
                ?? compactTime(parser, at: index, previous: output.last)
                ?? date(parser, at: index)
                ?? number(parser, at: index, previous: output.last)
            if let replacement {
                output += replacement.tokens
                index += replacement.consumed
            } else {
                output.append(tokens[index])
                index += 1
            }
        }
        tokens = output
    }

    // MARK: Units spelled as letters

    private func mergeSpelledUnits(_ tokens: inout [Token]) {
        var index = 1
        while index + 1 < tokens.count {
            let pair = tokens[index].lower + " " + tokens[index + 1].lower
            if let unit = Self.spelledPairs[pair], tokens[index].trail.isEmpty,
               Lexicon.isNumberLike(tokens[index - 1].lower) {
                tokens[index] = Token(core: unit, trail: tokens[index + 1].trail)
                tokens.remove(at: index + 1)
            }
            index += 1
        }
    }

    // MARK: Digit runs and phone numbers

    /// "one one two two" → 1122; ten digits → "98450 12345".
    private func digitRun(_ parser: NumberParser, at index: Int) -> Replacement? {
        var digits: [Int] = []
        var end = index
        while let digit = parser.singleDigit(end) {
            digits.append(digit)
            end += 1
            if !parser.flows(after: end - 1) { break }
        }
        guard digits.count >= 3 else { return nil }
        var text = digits.map(String.init).joined()
        if digits.count == 10 {
            text = String(text.prefix(5)) + " " + String(text.suffix(5))
        }
        return Replacement(tokens: [merged(text, parser.tokens, index..<end)], consumed: end - index)
    }

    /// The engine writes ten spoken digits the US way ("898-501-2344"). Regroup as 5 + 5.
    private func phoneNumber(_ parser: NumberParser, at index: Int) -> Replacement? {
        let token = parser.tokens[index]
        guard token.isWord else { return nil }
        let digits = token.core.filter(\.isNumber)
        let isOnlyDigitsAndDashes = token.core.allSatisfy { $0.isNumber || $0 == "-" }
        guard digits.count == 10, isOnlyDigitsAndDashes else { return nil }
        let text = String(digits.prefix(5)) + " " + String(digits.suffix(5))
        return Replacement(tokens: [Token(core: text, lead: token.lead, trail: token.trail)], consumed: 1)
    }

    /// "to 340 tomorrow" → "to 3:40 tomorrow": a clock time the engine wrote as one number.
    private func compactTime(_ parser: NumberParser, at index: Int, previous: Token?) -> Replacement? {
        let token = parser.tokens[index]
        guard token.isWord, (3...4).contains(token.core.count), token.core.allSatisfy(\.isNumber),
              let value = Int(token.core), (1...12).contains(value / 100), value % 100 < 60,
              let before = previous, before.isWord, before.trail.isEmpty,
              Self.timePrepositions.contains(before.lower) else { return nil }
        let following = parser.flows(after: index) ? parser.word(index + 1) : nil
        guard let following, Self.timeFollowers.contains(following) else { return nil }
        let minutes = value % 100
        let text = "\(value / 100):\(minutes < 10 ? "0" : "")\(minutes)"
        return Replacement(tokens: [Token(core: text, lead: token.lead, trail: token.trail)], consumed: 1)
    }

    // MARK: Dates

    /// "november seventeenth" → "November 17"; "seventeenth of november" → "17 November".
    private func date(_ parser: NumberParser, at index: Int) -> Replacement? {
        let tokens = parser.tokens
        if let month = parser.word(index), Lexicon.months.contains(month), parser.flows(after: index) {
            let day = parser.ordinal(index + 1) ?? parser.belowHundred(index + 1)
            guard let day, (1...31).contains(day.value) else { return nil }
            let end = index + 1 + day.length
            var monthToken = tokens[index]
            monthToken.capitalize()
            return Replacement(tokens: [monthToken, merged(String(day.value), tokens, (index + 1)..<end)], consumed: end - index)
        }
        if let day = parser.ordinal(index), (1...31).contains(day.value) {
            let ofIndex = index + day.length
            guard parser.flows(after: ofIndex - 1), parser.word(ofIndex) == "of", parser.flows(after: ofIndex),
                  let month = parser.word(ofIndex + 1), Lexicon.months.contains(month) else { return nil }
            var monthToken = tokens[ofIndex + 1]
            monthToken.capitalize()
            return Replacement(tokens: [Token(core: String(day.value), lead: tokens[index].lead), monthToken], consumed: ofIndex + 2 - index)
        }
        return nil
    }

    // MARK: Numbers in context

    private func number(_ parser: NumberParser, at index: Int, previous: Token?) -> Replacement? {
        let tokens = parser.tokens
        guard let first = parser.number(index) else { return nil }
        var end = index + first.length
        let previousWord = previous?.isWord == true && previous?.trail.isEmpty == true ? previous?.lower : nil
        func flowsOn() -> Bool { parser.flows(after: end - 1) }
        func emit(_ text: String, extra: [Token] = []) -> Replacement {
            Replacement(tokens: [merged(text, tokens, index..<end)] + extra, consumed: end - index + extra.count)
        }

        if flowsOn(), let second = parser.number(end) {
            // "twenty twenty six" → 2026
            if first.length == 1, first.value == 19 || first.value == 20, (10...99).contains(second.value),
               parser.digits(index) == nil {
                end += second.length
                return emit(String(first.value * 100 + second.value))
            }
            // "two fifteen" after "at" → 2:15
            if (1...12).contains(first.value), (10...59).contains(second.value),
               let previousWord, Self.timePrepositions.contains(previousWord) {
                end += second.length
                return emit("\(first.value):\(second.value)")
            }
            // Two numbers side by side with nothing to say what they mean: leave the words alone.
            if first.value < 10, parser.digits(index) == nil {
                let untouched = end + second.length
                return Replacement(tokens: Array(tokens[index..<untouched]), consumed: untouched - index)
            }
        }

        var text = NumberParser.format(first.value)

        // "two point five" → 2.5
        if flowsOn(), parser.word(end) == "point", parser.flows(after: end), parser.singleDigit(end + 1) != nil {
            var decimals = ""
            var cursor = end + 1
            while let digit = parser.singleDigit(cursor) {
                decimals += String(digit)
                cursor += 1
                if !parser.flows(after: cursor - 1) { break }
            }
            end = cursor
            return emit(text + "." + decimals)
        }

        let next = flowsOn() ? parser.word(end) : nil
        if next == "percent" {
            end += 1
            return emit(text + "%")
        }
        if let next, let symbol = Self.currencies[next] {
            end += 1
            return emit(symbol + text)
        }
        if let next, Self.bigUnits.contains(next) {
            // "two lakh rupees" → ₹2 lakh. The scale word stays a word.
            let scaleIndex = end
            if parser.flows(after: scaleIndex), let currency = parser.word(scaleIndex + 1),
               let symbol = Self.currencies[currency] {
                text = symbol + text
                let scale = Token(core: tokens[scaleIndex].core, trail: tokens[scaleIndex + 1].trail)
                let head = Token(core: text, lead: tokens[index].lead)
                return Replacement(tokens: [head, scale], consumed: scaleIndex + 2 - index)
            }
            return Replacement(tokens: [Token(core: text, lead: tokens[index].lead)], consumed: end - index)
        }
        if let next, Self.units.contains(next) {
            return Replacement(tokens: [Token(core: text, lead: tokens[index].lead)], consumed: end - index)
        }

        // Already digits and nothing to reshape.
        if parser.digits(index) != nil, first.length == 1 { return nil }
        if first.value >= 10 { return emit(text) }

        // One to nine stay words, except a clock time: "meet at six".
        if previousWord == "at" {
            let following = parser.word(end)
            let endsHere = end >= tokens.count || !tokens[end - 1].trail.isEmpty
            if endsHere || following.map(Self.timeFollowers.contains) == true {
                return emit(text)
            }
        }
        return nil
    }

    /// One token standing in for `range`, keeping the outer punctuation.
    private func merged(_ text: String, _ tokens: [Token], _ range: Range<Int>) -> Token {
        Token(core: text, lead: tokens[range.lowerBound].lead, trail: tokens[range.upperBound - 1].trail)
    }
}
