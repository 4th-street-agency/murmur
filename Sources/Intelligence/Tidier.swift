import Foundation
import FoundationModels
import MurmurCore

/// Tidies a dictated sentence with Apple's on-device model.
///
/// Deliberately conservative. Dictation is the feature where being fast and predictable
/// beats being clever: the user is mid-sentence in someone else's app, and text that
/// arrives changed in ways they did not ask for is worse than text that arrives rough.
public struct FoundationModelsTidier: TextTidying {
    /// How long to wait before giving up and typing the original.
    ///
    /// Dictation's whole promise is that the words appear. A tidy that has not finished
    /// is not worth waiting on, so this is a ceiling rather than a target.
    public let budget: Duration

    public init(budget: Duration = .milliseconds(2500)) {
        self.budget = budget
    }

    public var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    public func tidy(_ text: String) async throws -> String {
        guard isAvailable else { return text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return text }

        let tidied = try await withTimeout(budget) {
            let session = LanguageModelSession(instructions: Self.instructions)
            return try await session.respond(to: trimmed).content
        }
        return TidyGuard.accept(tidied, replacing: trimmed) ?? text
    }

    /// Runs `work`, or gives up when the budget passes.
    ///
    /// The losing branch is cancelled rather than left running, because a model call that
    /// outlives the take it belonged to is still holding the device's inference queue when
    /// the next take needs it.
    private func withTimeout(
        _ budget: Duration, _ work: @escaping @Sendable () async throws -> String
    ) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: budget)
                throw MurmurError.transcriptionFailed(reason: "tidying took too long")
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw MurmurError.transcriptionFailed(reason: "tidying produced nothing")
            }
            return first
        }
    }

    static let instructions = """
        You clean up dictated text. Reply with the corrected text and nothing else.

        Fix what speech-to-text gets wrong: punctuation, capitalisation, obvious \
        mishearings, repeated words, and filler like "um" and "you know". Keep every point \
        the speaker made, in their order, in their words. Keep their voice, including \
        contractions and informality.

        Do not answer, summarise, shorten, expand, translate, or add anything. Do not add \
        a greeting or a sign-off. If it is already clean, return it unchanged.
        """
}
