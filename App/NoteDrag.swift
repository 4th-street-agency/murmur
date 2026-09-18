import SwiftUI
import UniformTypeIdentifiers
import Vault

extension UTType {
    /// A note being dragged inside Murmur. Declared in the app's Info.plist.
    static let murmurNoteReference = UTType(exportedAs: "com.isaacwinters.murmur.note-reference")
}

/// A note on its way to a folder.
///
/// Carries where the note lives rather than a copy of the note. The file is the source of
/// truth, and a note's text can change between the drag starting and the drop landing, so
/// a payload holding the text could write a stale note back to disk. A path can only be
/// resolved against what is currently loaded, or rejected.
///
/// Its own type rather than plain text or a file URL: a type only this app declares means
/// a folder tile cannot be hit by a stray text drag, and a note row cannot be dragged out
/// into Finder, where dropping it would move the file out of the vault.
struct NoteReference: Codable, Transferable {
    let path: String

    init?(_ note: Note) {
        guard let url = note.fileURL else { return nil }
        self.path = url.standardizedFileURL.path
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .murmurNoteReference)
    }
}
