import Foundation
import Testing

@testable import Vault

/// What the copy button puts on the pasteboard.
///
/// The one piece of this app that routinely leaves it, so what it contains and what it
/// leaves out both matter: it is read by someone who does not have Murmur.
@Suite struct ShareableNoteTests {
    private func note() -> Note {
        var note = Note(title: "Kickoff", thoughts: "who said what", tags: ["client"])
        note.summary = "Dan wants the deck by Friday."
        note.transcript = "Dan: can we have the deck by Friday?"
        return note
    }

    @Test func itOpensWithTheTitleAsAHeading() {
        #expect(NoteWriter.shareable(note()).hasPrefix("# Kickoff\n"))
    }

    /// `type:` and `date:` are how this app finds a note again. To a reader they are
    /// clutter at the top, and most editors render them as a table.
    @Test func theFrontMatterIsLeftBehind() {
        let shared = NoteWriter.shareable(note())
        #expect(!shared.contains("---"))
        #expect(!shared.contains("type: note"))
        #expect(!shared.contains("date:"))
        #expect(!shared.contains("tags:"))
    }

    @Test func everySectionWithSomethingInItComesAlong() {
        let shared = NoteWriter.shareable(note())
        #expect(shared.contains("## Summary\n\nDan wants the deck by Friday."))
        #expect(shared.contains("## My thoughts\n\nwho said what"))
        #expect(shared.contains("## Transcript\n\nDan: can we have the deck by Friday?"))
    }

    /// An empty heading is worse than no heading: it reads as something missing.
    @Test func emptySectionsAreNotSentAsEmptyHeadings() {
        let shared = NoteWriter.shareable(Note(title: "Kickoff", thoughts: "just a thought"))
        #expect(shared.contains("## My thoughts"))
        #expect(!shared.contains("## Summary"))
        #expect(!shared.contains("## Transcript"))
    }

    @Test func aNoteWithNothingInItIsStillItsTitle() {
        #expect(NoteWriter.shareable(Note(title: "Kickoff")) == "# Kickoff\n")
    }

    /// The file on disk is unchanged by any of this: it is the front matter plus exactly
    /// what gets shared, which is what keeps one format rather than two drifting apart.
    @Test func theFileIsTheFrontMatterPlusWhatIsShared() {
        let note = note()
        #expect(NoteWriter.markdown(for: note).hasSuffix(NoteWriter.shareable(note)))
    }
}
