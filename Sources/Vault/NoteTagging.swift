import Foundation
import MurmurCore

/// Adding and removing a note's tags.
///
/// The rule is small and was written out twice already, once in the tag field inside a
/// note and once where several notes are tagged at a time. Two copies of "the same tag in
/// different case is the same tag" is one copy too many: the vault would end up holding
/// both `#acme` and `#Acme` and search would treat them as one while the sidebar showed
/// two.
public enum NoteTagging {
    /// The tags a note should have after `raw` is added.
    ///
    /// `raw` is what someone typed, so it may be several tags separated by commas, and it
    /// may have hashes on the front. Anything already there in any case is left as it was:
    /// the spelling that is in the vault wins over the spelling just typed, because notes
    /// already carry the first one.
    public static func adding(_ raw: String, to existing: [String]) -> [String] {
        var out = existing
        for tag in NoteWriter.tags(from: raw)
        where !out.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
            out.append(tag)
        }
        return out
    }

    /// The tags a note should have once `tag` is taken off, in any case it was written in.
    public static func removing(_ tag: String, from existing: [String]) -> [String] {
        existing.filter { $0.caseInsensitiveCompare(tag) != .orderedSame }
    }

    /// Every tag in use across these notes, sorted, so a menu can offer them.
    ///
    /// Folded by case, keeping the first spelling seen, which matches `adding`: what is
    /// already in the vault is what gets offered.
    public static func inUse(across notes: [Note]) -> [String] {
        var seen: [String: String] = [:]
        for note in notes {
            for tag in note.tags where seen[tag.lowercased()] == nil {
                seen[tag.lowercased()] = tag
            }
        }
        return seen.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}
