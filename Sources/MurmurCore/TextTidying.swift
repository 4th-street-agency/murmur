import Foundation

/// What a tidy attempt came to.
///
/// An enum rather than an optional string because the four ways a tidy can end are four
/// different things to know, and the log used to record one bit: whether the text changed.
/// That made a model correctly returning a clean sentence unchanged indistinguishable from
/// a model whose answer was thrown out, so nobody could say what the stage was worth.
public enum TidyOutcome: Sendable, Equatable {
    /// No model on this machine, so nothing was attempted.
    case unavailable
    /// The model returned what it was given. Nothing to do, and nothing wrong.
    case unchanged
    /// A tidy that passed the guard.
    case tidied(String)
    /// A tidy the guard refused, and why.
    case rejected(TidyGuard.Reason)
    /// The budget ran out first.
    case timedOut
    /// The model raised rather than answered. Where a refusal lands once the reply has a
    /// fixed shape and nothing to object in.
    case failed

    /// One word for the log.
    public var name: String {
        switch self {
        case .unavailable: "unavailable"
        case .unchanged: "unchanged"
        case .tidied: "tidied"
        case .rejected(let reason): "rejected:\(reason.rawValue)"
        case .timedOut: "timedOut"
        case .failed: "failed"
        }
    }

    /// The text to use, or nil to keep what was given.
    public var text: String? {
        if case .tidied(let text) = self { return text }
        return nil
    }
}

/// Cleans up a transcript before it is typed.
///
/// A protocol in `MurmurCore` so `Dictation` can take one without depending on
/// `Intelligence`, and so the controller can be tested against a stub rather than a model.
public protocol TextTidying: Sendable {
    /// Returns what became of the text. Never throws: dictation must not fail because
    /// cleanup did, and every way this can go wrong is one of the outcomes.
    func tidy(_ text: String) async -> TidyOutcome
}

/// The rules for accepting what a model gives back.
///
/// Its own type because the decision is the risky part, not the prompt: a model asked to
/// tidy a sentence will sometimes answer it instead, summarise it, or return nothing, and
/// any of those would be typed straight into whatever the user was writing.
public enum TidyGuard {
    public enum Reason: String, Sendable, Equatable {
        case empty
        case tooShort
        case tooLong
        /// Words that came from somewhere other than the speaker.
        case newContent
    }

    public enum Verdict: Sendable, Equatable {
        case unchanged
        case accepted(String)
        case rejected(Reason)
    }

    /// The longest run of consecutive words a tidy may introduce.
    ///
    /// A tidy is a near-copy by definition: it fixes punctuation and casing, drops filler,
    /// and now and then swaps a misheard word for the right one. Those are single words,
    /// or a short phrase at worst. A refusal, an answer or a sign-off is a block of
    /// sentences that the speaker never said, and arrives as one long run.
    static let allowedNewRun = 6

    /// Beyond this the alignment is not attempted and length alone decides.
    ///
    /// The alignment is quadratic. The longest take ever recorded here is 377 words, so
    /// this is far out of the way; it exists so that pasting a book into the tidier
    /// cannot hang the dictation path.
    static let alignmentLimit = 1200

    /// The tidied text when it is safe to use, or nil to keep the original.
    ///
    /// Kept as it was for the callers that only want the text. `judge` is the same
    /// decision with its reasoning left attached.
    public static func accept(_ tidied: String, replacing original: String) -> String? {
        switch judge(tidied, replacing: original) {
        case .unchanged: original.trimmingCharacters(in: .whitespacesAndNewlines)
        case .accepted(let text): text
        case .rejected: nil
        }
    }

    public static func judge(_ tidied: String, replacing original: String) -> Verdict {
        let cleaned = tidied.trimmingCharacters(in: .whitespacesAndNewlines)
        let spoken = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return .rejected(.empty) }
        if cleaned == spoken { return .unchanged }

        // Half the length is the same threshold the Refinery uses for its
        // content-preserving stages. Tidying is allowed to fix a sentence; it is not
        // allowed to delete half of one, which is what a model does when it decides to
        // summarise instead.
        guard cleaned.count >= spoken.count / 2 else { return .rejected(.tooShort) }
        // A model that has started explaining itself is not tidying. Nothing dictated in
        // one breath doubles in length by having its commas fixed.
        guard cleaned.count <= spoken.count * 2 + 40 else { return .rejected(.tooLong) }

        // And the check the two above cannot make. A refusal appended to a long paragraph
        // is only a tenth longer than what was said, so every length rule waves it
        // through; what gives it away is that none of its words came from the speaker.
        guard !introducesNewContent(cleaned, from: spoken) else {
            return .rejected(.newContent)
        }
        return .accepted(cleaned)
    }

    /// Whether the tidy contains a run of words the speaker did not say.
    ///
    /// Decided by aligning the two word sequences and looking for a stretch of the result
    /// that no part of the original accounts for. Order matters, which is what makes this
    /// work on a refusal built from ordinary words: "I", "cannot" and "this" may all
    /// appear earlier in a long take, but they cannot align there and also come after the
    /// words that follow them.
    static func introducesNewContent(_ tidied: String, from original: String) -> Bool {
        let spoken = words(of: original)
        let result = words(of: tidied)
        guard !result.isEmpty else { return false }
        guard spoken.count <= alignmentLimit, result.count <= alignmentLimit else {
            return false
        }

        let aligned = alignment(of: result, with: spoken)
        var run = 0
        for index in result.indices {
            if aligned.contains(index) {
                run = 0
            } else {
                run += 1
                if run > allowedNewRun { return true }
            }
        }
        return false
    }

    /// Comparable words: case and punctuation are exactly what a tidy is allowed to change.
    private static func words(of text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            .map(String.init)
    }

    /// Which words of `result` a longest common subsequence accounts for.
    private static func alignment(of result: [String], with spoken: [String]) -> Set<Int> {
        let rows = spoken.count, columns = result.count
        guard rows > 0, columns > 0 else { return [] }
        var table = [[Int]](repeating: [Int](repeating: 0, count: columns + 1), count: rows + 1)
        for row in stride(from: rows - 1, through: 0, by: -1) {
            for column in stride(from: columns - 1, through: 0, by: -1) {
                table[row][column] = spoken[row] == result[column]
                    ? table[row + 1][column + 1] + 1
                    : max(table[row + 1][column], table[row][column + 1])
            }
        }

        var aligned = Set<Int>()
        var row = 0
        var column = 0
        while row < rows, column < columns {
            if spoken[row] == result[column] {
                aligned.insert(column)
                row += 1
                column += 1
            } else if table[row + 1][column] >= table[row][column + 1] {
                row += 1
            } else {
                column += 1
            }
        }
        return aligned
    }
}
