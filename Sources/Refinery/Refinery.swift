import Foundation
import MurmurCore

public struct RefinementOutcome: Sendable, Equatable {
    public let text: String
    /// How many stages were discarded for destroying their input. Always zero in normal
    /// operation, so a non-zero value in the field is a defect worth finding.
    public let guardTrips: Int
}

/// Cleans up a transcript between recognition and injection.
///
/// Pure, synchronous and non-throwing by contract. Dictation must never fail, slow down, or
/// lose a take because of text cleanup, so there is nowhere for an error to come from.
public struct Refinery: Sendable {
    private let settings: RefinerySettings
    private let normalizer: (any TextNormalizing)?

    public init(settings: RefinerySettings, normalizer: (any TextNormalizing)? = nil) {
        self.settings = settings
        self.normalizer = normalizer
    }

    public func refine(_ raw: String) -> String { outcome(for: raw).text }

    public func outcome(for raw: String) -> RefinementOutcome {
        guard !raw.isEmpty else { return RefinementOutcome(text: raw, guardTrips: 0) }

        var text = raw
        var trips = 0

        // Length-shifting stages. Filler removal is supposed to shorten and snippet
        // expansion to lengthen, so neither is length-checked; both are bounded by the
        // emptiness rule at the end.
        if settings.removesFillers {
            text = FillerRule.apply(text, fillers: settings.fillers)
        }
        text = SnippetRule.apply(text, snippets: settings.snippets)

        // Before the vocabulary and the tidy pass. Marks put in here are what the tidy
        // pass then pulls tight against the word in front of them, and what the
        // capitalisation pass reads to find where one sentence ends and the next starts.
        if settings.appliesSpokenPunctuation {
            text = SpokenPunctuationRule.apply(text, commands: settings.punctuation)
        }

        // Content-preserving stages. These may correct and reshape but must never delete
        // half the content, which is exactly what decode-time boosting did.
        (text, trips) = guarding(
            VocabularyRule.apply(text, vocabulary: settings.vocabulary), from: text, trips)

        if settings.appliesInverseTextNormalization, let normalizer {
            (text, trips) = guarding(normalizer.normalize(text), from: text, trips)
        }

        (text, trips) = guarding(TidyRule.apply(text), from: text, trips)

        // Last, so it reads the punctuation every earlier stage settled on. It only ever
        // raises the case of a letter, so it cannot destroy its input and is not guarded.
        if settings.capitalisesSentences {
            text = CapitalisationRule.apply(text)
        }

        // Whole-pipeline rule: never hand back nothing for something.
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return RefinementOutcome(text: raw, guardTrips: trips + 1)
        }
        return RefinementOutcome(text: text, guardTrips: trips)
    }

    /// Discard a stage that destroyed its input.
    ///
    /// Counts non-whitespace characters, not total length, so the tidy stage collapsing
    /// runs of spaces is never mistaken for destruction.
    private func guarding(
        _ output: String, from input: String, _ trips: Int
    ) -> (String, Int) {
        let before = input.reduce(into: 0) { count, c in if !c.isWhitespace { count += 1 } }
        let after = output.reduce(into: 0) { count, c in if !c.isWhitespace { count += 1 } }
        if before > 0, after * 2 < before { return (input, trips + 1) }
        return (output, trips)
    }
}
