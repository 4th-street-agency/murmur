import Foundation

public struct DictationTake: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let startedAt: Date
    public let text: String
    /// What the model heard, when refinement changed it. Nil when the refined text is the
    /// transcript as recognised, so the common case adds nothing to the vault.
    ///
    /// Carries the same redaction obligation as `text`: a take refused in a security
    /// context must never put spoken words here.
    public let rawText: String?
    public let appName: String
    public let appBundleID: String
    public let confidence: Float
    /// How long the take was held, in seconds. Nil for takes recorded before this was
    /// captured, which is why every statistic derived from it says how many takes it had
    /// to work with.
    public let duration: TimeInterval?
    public var wasInserted: Bool

    public init(
        id: UUID = UUID(),
        startedAt: Date,
        text: String,
        rawText: String? = nil,
        appName: String,
        appBundleID: String,
        confidence: Float,
        duration: TimeInterval? = nil,
        wasInserted: Bool = false
    ) {
        self.id = id
        self.startedAt = startedAt
        self.text = text
        // The redaction placeholder and the spoken words can never coexist on one take.
        //
        // `rawText` holds the unrefined transcript, so it is exactly the field a spoken
        // password survives in. Murmur refuses to type into a password field, and writing
        // those words to a Markdown file that Obsidian indexes and Git tracks would defeat
        // that guard. Enforcing it here rather than in `redacted(_:)` alone is what makes
        // it structural: every construction path goes through this initialiser, so the
        // dangerous combination is not representable, however the take is built.
        //
        // An empty string is coerced to nil for the same reason a caller means by it:
        // nothing changed, and only nil renders correctly.
        let carriesRedaction = (text == Self.redactionPlaceholder)
        let trimmedRaw = (rawText?.isEmpty == true) ? nil : rawText
        self.rawText = carriesRedaction ? nil : trimmedRaw
        self.appName = appName
        self.appBundleID = appBundleID
        self.confidence = confidence
        self.duration = duration
        self.wasInserted = wasInserted
    }
}

extension DictationTake {
    /// What the vault stores in place of the words when a take is refused for a security
    /// reason.
    public static let redactionPlaceholder = "[redacted: refused in a password context]"

    /// A take refused in a security context: the words are removed rather than stored.
    ///
    /// A convenience for building one, not the source of the guarantee. Murmur declines to
    /// type into a password field, and writing those same words to a Markdown file that
    /// Obsidian indexes and Git tracks would defeat the guard entirely. `rawText` holds the
    /// unrefined transcript, so it is exactly the field a spoken password would survive in.
    /// The initialiser drops `rawText` whenever `text` is the redaction placeholder, so a
    /// redacted take carrying the spoken words is not representable through any
    /// construction path, not merely discouraged through this one.
    public static func redacted(
        id: UUID = UUID(),
        startedAt: Date,
        appName: String,
        appBundleID: String,
        confidence: Float
    ) -> DictationTake {
        DictationTake(
            id: id,
            startedAt: startedAt,
            text: redactionPlaceholder,
            rawText: nil,
            appName: appName,
            appBundleID: appBundleID,
            confidence: confidence,
            duration: nil,
            wasInserted: false
        )
    }
}
