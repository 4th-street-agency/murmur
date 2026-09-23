import Foundation
import MurmurCore

/// What a set of ticked rows means, once the list underneath them has moved on.
///
/// A selection is held as identifiers rather than notes, because the list is reloaded from
/// disk whenever anything changes and the `Note` values in it are replaced. Identifiers
/// survive that; they just stop referring to anything when a note is deleted, moved out of
/// the open folder, or renamed into a different file. Left alone they accumulate, and a
/// button reading "Delete 3 notes" acts on two.
public enum NoteSelection {
    /// The notes these identifiers actually refer to, in the order the list has them.
    ///
    /// Order matters because it is what a confirmation lists and what gets deleted, and a
    /// set has none of its own.
    public static func notes(for ids: Set<String>, in notes: [Note]) -> [Note] {
        notes.filter { ids.contains($0.id) }
    }

    /// The identifiers worth keeping once the list has changed underneath.
    public static func pruned(_ ids: Set<String>, to notes: [Note]) -> Set<String> {
        ids.intersection(notes.map(\.id))
    }

    /// "1 note" or "3 notes".
    ///
    /// Here rather than written out at each place that needs it, because a button and the
    /// confirmation it opens have to agree about the number and about the word after it,
    /// and the two were going to be written separately.
    public static func noteCount(_ count: Int) -> String {
        "\(count) note\(count == 1 ? "" : "s")"
    }

    /// Whether every note listed is already ticked, which is what tells a Select all
    /// button whether it has anything left to do.
    public static func isEverything(_ ids: Set<String>, of notes: [Note]) -> Bool {
        !notes.isEmpty && notes.allSatisfy { ids.contains($0.id) }
    }
}
