import Foundation
import MurmurCore
import Testing
@testable import Vault

private func note(_ title: String, tags: [String]) -> Note {
    var note = Note()
    note.title = title
    note.tags = tags
    note.fileURL = URL(fileURLWithPath: "/tmp/murmur-test/\(title).md")
    return note
}

@Test func aTagIsAdded() {
    #expect(NoteTagging.adding("acme", to: []) == ["acme"])
    #expect(NoteTagging.adding("onsite", to: ["acme"]) == ["acme", "onsite"])
}

@Test func aHashIsStrippedAndCommasSplitSeveralAtOnce() {
    #expect(NoteTagging.adding("#acme, onsite", to: []) == ["acme", "onsite"])
}

@Test func theSameTagIsNotAddedTwice() {
    #expect(NoteTagging.adding("acme", to: ["acme"]) == ["acme"])
}

@Test func caseDoesNotMakeItADifferentTag() {
    // Otherwise the vault ends up holding both #acme and #Acme, and search folds them
    // while the sidebar shows two.
    #expect(NoteTagging.adding("ACME", to: ["acme"]) == ["acme"])
}

@Test func theSpellingAlreadyInTheVaultIsTheOneThatStays() {
    // Notes already carry it. Rewriting them all to match what was just typed would be a
    // lot of writing to change nothing.
    #expect(NoteTagging.adding("Acme", to: ["acme"]) == ["acme"])
}

@Test func emptyInputAddsNothing() {
    #expect(NoteTagging.adding("", to: ["acme"]) == ["acme"])
    #expect(NoteTagging.adding("  , ,#", to: ["acme"]) == ["acme"])
}

@Test func aTagIsRemovedWhateverCaseItWasWrittenIn() {
    #expect(NoteTagging.removing("ACME", from: ["acme", "onsite"]) == ["onsite"])
}

@Test func removingSomethingThatIsNotThereChangesNothing() {
    #expect(NoteTagging.removing("nope", from: ["acme"]) == ["acme"])
}

@Test func addingThenRemovingIsWhereItStarted() {
    let after = NoteTagging.adding("onsite", to: ["acme"])
    #expect(NoteTagging.removing("onsite", from: after) == ["acme"])
}

@Test func theTagsInUseAreListedOnce() {
    let notes = [note("a", tags: ["acme", "onsite"]), note("b", tags: ["acme", "urgent"])]
    #expect(NoteTagging.inUse(across: notes) == ["acme", "onsite", "urgent"])
}

@Test func tagsInUseAreFoldedByCaseKeepingTheFirstSpelling() {
    let notes = [note("a", tags: ["Acme"]), note("b", tags: ["acme"])]
    #expect(NoteTagging.inUse(across: notes) == ["Acme"])
}

@Test func aVaultWithNoTagsOffersNone() {
    #expect(NoteTagging.inUse(across: [note("a", tags: [])]).isEmpty)
}

@Test func everyTagOfferedCanBeAddedWithoutChangingTheNoteThatHasIt() {
    // The property behind the menu: picking a tag a note already carries is a no-op, not
    // a second copy of it.
    let notes = [note("a", tags: ["Acme", "onsite"])]
    for tag in NoteTagging.inUse(across: notes) {
        #expect(NoteTagging.adding(tag, to: notes[0].tags) == notes[0].tags)
    }
}
