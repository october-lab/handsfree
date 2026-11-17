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

/// Why a model call produced nothing usable.
public enum TextAIError: Error, Sendable {
    case unavailable
    /// The text did not fit the model's context window.
    case contextOverflow
}

/// The model-backed cleanup step. Kept behind a protocol so another model can replace it.
public protocol TextAICleaner: Sendable {
    /// Loads the model so the call after the stop tap doesn't pay for it.
    func prewarm() async
    /// Cleans one piece of dictated text. `previous` is the cleaned sentence before it, for context only.
    /// List items come back on their own lines, starting with "- " or "1. ".
    func clean(text: String, previous: String?) async throws -> String
}
