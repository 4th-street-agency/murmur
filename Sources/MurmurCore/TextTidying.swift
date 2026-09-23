import Foundation

/// Cleans up a transcript before it is typed.
///
/// A protocol in `MurmurCore` so `Dictation` can take one without depending on
/// `Intelligence`, and so the controller can be tested against a stub rather than a model.
public protocol TextTidying: Sendable {
    /// Returns a tidied version, or throws to leave the text alone.
    func tidy(_ text: String) async throws -> String
}

/// The rules for accepting what a model gives back.
///
/// Its own type because the decision is the risky part, not the prompt: a model asked to
/// tidy a sentence will sometimes answer it instead, summarise it, or return nothing, and
/// any of those would be typed straight into whatever the user was writing.
public enum TidyGuard {
    /// The tidied text when it is safe to use, or nil to keep the original.
    ///
    /// Half the length is the same threshold the Refinery uses for its content-preserving
    /// stages. Tidying is allowed to fix a sentence; it is not allowed to delete half of
    /// one, which is what a model does when it decides to summarise instead.
    public static func accept(_ tidied: String, replacing original: String) -> String? {
        let cleaned = tidied.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        guard cleaned.count >= original.count / 2 else { return nil }
        // A model that has started explaining itself is not tidying. Nothing dictated in
        // one breath doubles in length by having its commas fixed.
        guard cleaned.count <= original.count * 2 + 40 else { return nil }
        return cleaned
    }
}
