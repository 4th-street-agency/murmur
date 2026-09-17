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
    public var wasInserted: Bool

    public init(
        id: UUID = UUID(),
        startedAt: Date,
        text: String,
        rawText: String? = nil,
        appName: String,
        appBundleID: String,
        confidence: Float,
        wasInserted: Bool = false
    ) {
        self.id = id
        self.startedAt = startedAt
        self.text = text
        self.rawText = rawText
        self.appName = appName
        self.appBundleID = appBundleID
        self.confidence = confidence
        self.wasInserted = wasInserted
    }
}

extension DictationTake {
    /// What the vault stores in place of the words when a take is refused for a security
    /// reason.
    public static let redactionPlaceholder = "[redacted: refused in a password context]"

    /// A take refused in a security context: the words are removed rather than stored.
    ///
    /// A factory rather than a convention. Murmur declines to type into a password field,
    /// and writing those same words to a Markdown file that Obsidian indexes and Git
    /// tracks would defeat the guard entirely. `rawText` holds the unrefined transcript,
    /// so it is exactly the field a spoken password would survive in. Callers cannot
    /// build a redacted take that still carries it, because this initialiser is the only
    /// way to make one and it does not take the words at all.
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
            wasInserted: false
        )
    }
}
