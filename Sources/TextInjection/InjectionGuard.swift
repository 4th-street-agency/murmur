import Foundation

public struct InjectionContext: Sendable, Equatable {
    public let secureInputEnabled: Bool
    public let focusedElementRole: String
    public let frontmostBundleID: String
    public let blockedBundleIDs: Set<String>

    public init(
        secureInputEnabled: Bool,
        focusedElementRole: String,
        frontmostBundleID: String,
        blockedBundleIDs: Set<String>
    ) {
        self.secureInputEnabled = secureInputEnabled
        self.focusedElementRole = focusedElementRole
        self.frontmostBundleID = frontmostBundleID
        self.blockedBundleIDs = blockedBundleIDs
    }
}

public enum InjectionDecision: Sendable, Equatable {
    case allow
    case refuse(reason: String)
}

/// Decides whether text may be typed into the current context.
/// Pure: it reads a snapshot and returns a decision, so every rule is unit tested.
public enum InjectionGuard {
    public static func decide(_ context: InjectionContext) -> InjectionDecision {
        if context.secureInputEnabled {
            return .refuse(reason: "secure input is enabled")
        }
        if context.focusedElementRole == "AXSecureTextField" {
            return .refuse(reason: "the focused field is a password field")
        }
        if context.blockedBundleIDs.contains(context.frontmostBundleID) {
            return .refuse(reason: "dictation is switched off for this app")
        }
        return .allow
    }
}
