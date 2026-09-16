import Foundation

/// Replaces known spoken forms with their written forms.
///
/// The one property this must never lose: a substitution replaces a matched span and
/// changes nothing else. Decode-time vocabulary boosting was rejected for this plan
/// precisely because it rewrote whole spans, turning "Let's ship murmur today" into
/// "Let's Murmur" (spec section 1.2). A regex replacement of a bounded match cannot do
/// that, but only if the matching happens in a single pass over the original text (see
/// `PhraseReplacer`): applying entries one at a time over a mutable string would let a
/// later entry re-match text an earlier entry's own replacement just wrote.
public enum VocabularyRule {
    public static func apply(_ text: String, vocabulary: [VocabularyEntry]) -> String {
        PhraseReplacer.replace(
            in: text,
            pairs: vocabulary.map { (find: $0.spoken, write: $0.written) }
        )
    }
}
