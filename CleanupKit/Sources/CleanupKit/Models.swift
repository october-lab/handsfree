/// How much cleanup the user wants.
public enum CleanupMode: String, CaseIterable, Sendable {
    /// Rules, then the language model on sentences that need it.
    case smart
    /// Rules only.
    case light
    /// Nothing but spoken commands.
    case raw
}

/// What kind of app the text is going into.
public enum ContextMode: String, CaseIterable, Sendable {
    case standard
    /// Mail and documents: slightly formal.
    case writing
    /// Chat apps: casual, change as little as possible.
    case chat
    /// Code editors and terminals: no rewriting, spoken symbols become characters.
    case code
}

/// The tone hint given to the language model.
public enum Tone: Sendable {
    case neutral
    case formal
    case casual

    public init(context: ContextMode) {
        switch context {
        case .writing: self = .formal
        case .chat: self = .casual
        case .standard, .code: self = .neutral
        }
    }
}

/// A personal dictionary entry: when the engine hears `heard`, write `replacement`.
public struct Replacement: Sendable, Equatable {
    public var heard: String
    public var replacement: String

    public init(heard: String, replacement: String) {
        self.heard = heard
        self.replacement = replacement
    }
}

/// Structured result from the language model for one sentence.
public struct AIOutput: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case plain
        case bulletList
        case numberedList
    }

    public var kind: Kind
    /// The cleaned sentence for `plain`; the lead-in before the items for a list (may be empty).
    public var text: String
    public var items: [String]

    public init(kind: Kind, text: String, items: [String] = []) {
        self.kind = kind
        self.text = text
        self.items = items
    }
}

/// The model-backed cleanup step. Kept behind a protocol so another model can replace it.
public protocol SentenceAICleaner: Sendable {
    /// Loads the model so the first sentence doesn't pay for it.
    func prewarm() async
    /// Cleans one sentence. `previous` is the cleaned sentence before it, for context only.
    func clean(sentence: String, previous: String?) async throws -> AIOutput
}
