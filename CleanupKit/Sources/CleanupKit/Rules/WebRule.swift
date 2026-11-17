/// Spoken emails, links and handles:
/// "sam at samwen dot com" → sam@samwen.com, "october apps dot com slash support" →
/// octoberapps.com/support, "at div builds on x" → @divbuilds on X.
struct WebRule {
    private static let topLevelDomains: Set<String> = [
        "com", "in", "org", "net", "io", "co", "app", "dev", "ai", "edu", "gov", "me", "uk", "xyz",
    ]
    /// Words that cannot be part of a spoken domain name.
    private static let boundaryWords: Set<String> = Lexicon.functionWords.union([
        "go", "visit", "open", "see", "check", "website", "site", "link", "email", "mail", "page",
    ])
    static let platforms: [String: String] = [
        "x": "X", "twitter": "Twitter", "instagram": "Instagram", "insta": "Insta", "linkedin": "LinkedIn",
        "github": "GitHub", "threads": "Threads", "youtube": "YouTube", "tiktok": "TikTok",
        "telegram": "Telegram", "discord": "Discord",
    ]
    private static let maxNameWords = 3
    static let emailProviders: Set<String> = [
        "gmail", "yahoo", "outlook", "hotmail", "icloud", "proton", "protonmail",
    ]
    /// What is left of a misheard "at the rate" when it sticks to the domain: "redgmail.com".
    private static let gluedJunk = ["attherate", "therate", "anthraid", "rate", "red", "the"]
    /// Spoken forms of "@". The misheard ones count only before a well-known email provider.
    private static let atForms: [(words: [String], anyDomain: Bool)] = [
        (["at", "the", "rate", "of"], true), (["at", "the", "rate"], true), (["at", "the", "red"], false),
        (["at", "rate"], true), (["and", "rate"], false), (["and", "red"], false), (["at", "the"], false),
        (["anthraid"], false),
    ]

    func apply(_ tokens: inout [Token]) {
        unglueDomains(&tokens)
        spokenAtSigns(&tokens)
        addresses(&tokens)
        writtenDomainEmails(&tokens)
        lowercaseEmails(&tokens)
        handles(&tokens)
    }

    // MARK: "At the rate"

    /// "gmail.com", "yahoo.co.in": a well-known email provider.
    private static func isProviderDomain(_ text: some StringProtocol) -> Bool {
        guard let dot = text.firstIndex(of: "."), text.index(after: dot) < text.endIndex else { return false }
        return emailProviders.contains(String(text[..<dot]))
    }

    /// "anthraidgmail.com" → "at gmail.com"; "dpj@thegmail.com" → "dpj@gmail.com".
    private func unglueDomains(_ tokens: inout [Token]) {
        var index = 0
        while index < tokens.count {
            defer { index += 1 }
            guard tokens[index].isWord else { continue }
            let lower = tokens[index].lower
            let at = lower.firstIndex(of: "@")
            let domain = at.map { lower[lower.index(after: $0)...] } ?? lower[...]
            guard let junk = Self.gluedJunk.first(where: { domain.hasPrefix($0) }) else { continue }
            let rest = domain.dropFirst(junk.count)
            guard Self.isProviderDomain(rest) else { continue }

            if let at {
                tokens[index].core = String(lower[...at]) + rest
                continue
            }
            tokens[index].core = String(rest)
            // Drop what is left of the phrase in front ("and", "at the") and say "at" once.
            var first = index
            if first >= 2, tokens[first - 2].lower == "at", tokens[first - 1].lower == "the" {
                first -= 2
            } else if first >= 1, ["and", "at"].contains(tokens[first - 1].lower) {
                first -= 1
            }
            tokens.replaceSubrange(first..<index, with: [Token(core: "at")])
            index = first + 1
        }
    }

    /// "dpj at the rate gmail dot com" → "dpj at gmail dot com", ready for the email rules.
    private func spokenAtSigns(_ tokens: inout [Token]) {
        var index = 1
        while index < tokens.count {
            defer { index += 1 }
            guard tokens[index - 1].isWord, tokens[index - 1].trail.isEmpty else { continue }
            for form in Self.atForms {
                let end = index + form.words.count
                guard end < tokens.count else { continue }
                let slice = tokens[index..<end]
                guard slice.map(\.lower) == form.words, slice.allSatisfy({ $0.isWord && $0.trail.isEmpty }),
                      domainFollows(tokens, at: end, anyDomain: form.anyDomain) else { continue }
                tokens.replaceSubrange(index..<end, with: [Token(core: "at")])
                break
            }
        }
    }

    private func domainFollows(_ tokens: [Token], at index: Int, anyDomain: Bool) -> Bool {
        let token = tokens[index]
        guard token.isWord else { return false }
        if !token.core.contains("@"), Lexicon.isLink(token.core) {
            return anyDomain || Self.isProviderDomain(token.lower)
        }
        let reach = anyDomain ? Self.maxNameWords : 1
        for dot in (index + 1)...(index + reach) where dot + 1 < tokens.count {
            guard tokens[dot].lower == "dot", Self.topLevelDomains.contains(tokens[dot + 1].lower) else { continue }
            return anyDomain || Self.emailProviders.contains(token.lower)
        }
        return false
    }

    /// Email addresses are written in lowercase.
    private func lowercaseEmails(_ tokens: inout [Token]) {
        for index in tokens.indices where tokens[index].isWord {
            let core = tokens[index].core
            guard let at = core.firstIndex(of: "@"), at != core.startIndex, core[at...].contains(".") else { continue }
            tokens[index].core = core.lowercased()
        }
    }

    // MARK: Emails and links

    private func addresses(_ tokens: inout [Token]) {
        var index = 1
        while index + 1 < tokens.count {
            guard isPlain(tokens[index], "dot"), Self.topLevelDomains.contains(tokens[index + 1].lower),
                  let start = nameStart(tokens, before: index) else {
                index += 1
                continue
            }
            var text = tokens[start.first..<index].map { $0.lower == "dot" ? "." : $0.lower }.joined()
            if let local = start.local {
                text = tokens[local].lower + "@" + text
            }
            var end = index
            // ".com", then any ".in" or "/support" that follows.
            while end + 1 < tokens.count, tokens[end].trail.isEmpty, tokens[end + 1].isWord {
                if tokens[end].lower == "dot", Self.topLevelDomains.contains(tokens[end + 1].lower) {
                    text += "." + tokens[end + 1].lower
                } else if tokens[end].lower == "slash" {
                    text += "/" + tokens[end + 1].lower
                } else {
                    break
                }
                end += 2
            }
            let first = start.local ?? start.first
            let merged = Token(core: text, lead: tokens[first].lead, trail: tokens[end - 1].trail)
            tokens.replaceSubrange(first..<end, with: [merged])
            index = first + 1
        }
    }

    /// Walks back from "dot" over the words of the name. Finds the local part if it is an email.
    private func nameStart(_ tokens: [Token], before dot: Int) -> (first: Int, local: Int?)? {
        var first = dot
        var words = 0
        while first > 0, words < Self.maxNameWords {
            let token = tokens[first - 1]
            guard token.isWord, token.trail.isEmpty, token.lead.isEmpty else { break }
            if token.lower == "at" {
                let local = first - 2
                guard words > 0, local >= 0, tokens[local].isWord, tokens[local].trail.isEmpty,
                      !Self.boundaryWords.contains(tokens[local].lower) else { break }
                return (first, local)
            }
            if token.lower != "dot" {
                guard !Self.boundaryWords.contains(token.lower) else { break }
                words += 1
            }
            first -= 1
        }
        return words > 0 ? (first, nil) : nil
    }

    /// "dev at example.com", where the engine already wrote the domain, → dev@example.com.
    private func writtenDomainEmails(_ tokens: inout [Token]) {
        var index = 1
        while index + 1 < tokens.count {
            let local = tokens[index - 1]
            let domain = tokens[index + 1]
            if isPlain(tokens[index], "at"), local.isWord, local.trail.isEmpty, domain.isWord,
               !Self.boundaryWords.contains(local.lower), !domain.core.contains("@"), Lexicon.isLink(domain.core) {
                let merged = Token(
                    core: local.lower + "@" + domain.core.lowercased(),
                    lead: local.lead,
                    trail: domain.trail
                )
                tokens.replaceSubrange((index - 1)...(index + 1), with: [merged])
            }
            index += 1
        }
    }

    // MARK: Handles

    /// "at" + a short name + "on" + a platform. Plain "at the office" is never touched.
    private func handles(_ tokens: inout [Token]) {
        var index = 0
        while index < tokens.count {
            guard isPlain(tokens[index], "at") else {
                index += 1
                continue
            }
            for length in 1...Self.maxNameWords {
                let onIndex = index + 1 + length
                guard onIndex + 1 < tokens.count else { break }
                let name = tokens[(index + 1)..<onIndex]
                guard name.allSatisfy({ $0.isWord && $0.trail.isEmpty && !Self.boundaryWords.contains($0.lower) }) else { break }
                guard tokens[onIndex].lower == "on", let platform = Self.platforms[tokens[onIndex + 1].lower] else { continue }

                tokens[onIndex + 1].core = platform
                let handle = Token(core: "@" + name.map(\.lower).joined(), lead: tokens[index].lead)
                tokens.replaceSubrange(index..<onIndex, with: [handle])
                break
            }
            index += 1
        }
    }

    private func isPlain(_ token: Token, _ word: String) -> Bool {
        token.isWord && token.lower == word && token.trail.isEmpty
    }
}
