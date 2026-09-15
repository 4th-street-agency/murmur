import Foundation

public struct DictationTake: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let startedAt: Date
    public let text: String
    public let appName: String
    public let appBundleID: String
    public let confidence: Float
    public var wasInserted: Bool

    public init(
        id: UUID = UUID(),
        startedAt: Date,
        text: String,
        appName: String,
        appBundleID: String,
        confidence: Float,
        wasInserted: Bool = false
    ) {
        self.id = id
        self.startedAt = startedAt
        self.text = text
        self.appName = appName
        self.appBundleID = appBundleID
        self.confidence = confidence
        self.wasInserted = wasInserted
    }
}
