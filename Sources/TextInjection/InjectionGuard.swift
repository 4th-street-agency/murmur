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

/// Why an injection was refused.
///
/// Structured rather than a bare string because Task 12 must distinguish a refusal
/// made for a *security* reason from a benign one: the dictated words are written to
/// the vault for recovery, and words refused at a password prompt must never be.
/// Matching on prose to make that decision would be one typo away from writing a
/// password to disk.
public enum InjectionRefusal: Sendable, Equatable {
    case secureInputEnabled
    case passwordField
    case appBlocked

    /// True when the refusal means the text must not be persisted anywhere.
    public var isSecurityContext: Bool {
        switch self {
        case .secureInputEnabled, .passwordField: return true
        case .appBlocked:                          return false
        }
    }

    public var message: String {
        switch self {
        case .secureInputEnabled: return "secure input is enabled"
        case .passwordField:      return "the focused field is a password field"
        case .appBlocked:         return "dictation is switched off for this app"
        }
    }
}

public enum InjectionDecision: Sendable, Equatable {
    case allow
    case refuse(InjectionRefusal)
}

/// Decides whether text may be typed into the current context.
/// Pure: it reads a snapshot and returns a decision, so every rule is unit tested.
public enum InjectionGuard {
    public static func decide(_ context: InjectionContext) -> InjectionDecision {
        if context.secureInputEnabled {
            return .refuse(.secureInputEnabled)
        }
        if context.focusedElementRole == "AXSecureTextField" {
            return .refuse(.passwordField)
        }
        if context.blockedBundleIDs.contains(context.frontmostBundleID) {
            return .refuse(.appBlocked)
        }
        return .allow
    }
}
