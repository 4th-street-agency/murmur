import Foundation
import HotkeyEngine

/// What dictation is doing, and the one line the menu bar says about it.
///
/// One value rather than a string the app assigns from five places. The menu's wording and
/// the keyboard tap's existence now come from the same thing, so they cannot drift apart,
/// and `isListening` is the only way to ask whether the key is being watched.
///
/// That matters more since dictation can be switched off. The menu's own comment says a
/// dictation app that silently does nothing is indistinguishable from a broken one, and an
/// off switch is a new way to reach exactly that: a tap torn down while the menu still
/// says to hold a key.
public enum DictationAvailability: Equatable, Sendable {
    /// Launched, not yet set up.
    case starting
    /// macOS will not let anything watch the keyboard until the user says so.
    case needsAccessibility
    /// Switched off by the user. A choice, not a fault.
    case off
    /// Watching the keyboard for this key.
    case listening(HotkeyKey)
    /// Tried and could not. Carries the reason as given.
    case unavailable(String)

    /// Whether the keyboard is actually being watched.
    public var isListening: Bool {
        if case .listening = self { return true }
        return false
    }

    public var menuText: String {
        switch self {
        case .starting:
            "Starting…"
        case .needsAccessibility:
            "Waiting for Accessibility permission"
        case .off:
            "Dictation is off"
        case .listening(let key):
            "Hold \(key.displayName) to dictate"
        case .unavailable(let reason):
            "Dictation unavailable: \(reason)"
        }
    }
}
