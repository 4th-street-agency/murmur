import Foundation

/// Matching notes against what was typed in the search field.
///
/// In the Vault rather than beside the view, because this is the part that can be wrong
/// in a way a screenshot will not show: a search that quietly drops a note looks exactly
/// like a vault that does not contain it.
public enum NoteSearch {
    /// Notes matching every term in `query`.
    ///
    /// Terms are separated by spaces and combined with AND, because a second word is
    /// typed to narrow a result, never to widen it. A term beginning with `#` matches
    /// tags only; anything else matches the note's whole text, tags included.
    public static func filter(_ notes: [Note], query: String) -> [Note] {
        let terms = query.lowercased().split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return notes }
        return notes.filter { note in
            terms.allSatisfy { term in
                if term.hasPrefix("#") {
                    let wanted = String(term.dropFirst())
                    // A lone "#" is someone mid-word, not a filter that matches nothing.
                    guard !wanted.isEmpty else { return true }
                    // Prefix, not contains: "#cli" should find "client" while typing, and
                    // a tag is short enough that matching its middle is noise.
                    return note.tags.contains { $0.lowercased().hasPrefix(wanted) }
                }
                return note.searchText.contains(term)
            }
        }
    }
}
