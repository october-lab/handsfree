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

    func apply(_ tokens: inout [Token]) {
        addresses(&tokens)
        writtenDomainEmails(&tokens)
        handles(&tokens)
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
