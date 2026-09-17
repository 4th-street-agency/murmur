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
