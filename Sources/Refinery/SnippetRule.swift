import Foundation

/// Expands spoken cues into stored text.
///
/// Cues match only as complete phrases. A cue that matched inside a longer word would
/// rewrite text the user never meant as a cue, and an expansion is not something the user
/// can easily undo mid-sentence. Matching happens in a single pass over the original text
/// (see `PhraseReplacer`), so one cue's expansion can never be re-matched and mangled by
/// another cue.
public enum SnippetRule {
    public static func apply(_ text: String, snippets: [SnippetEntry]) -> String {
        PhraseReplacer.replace(
            in: text,
            pairs: snippets.map { (find: $0.cue, write: $0.expansion) }
        )
    }
}
