import Foundation
import MurmurCore
import Testing
@testable import Vault

/// A note as the list holds one: read from the vault, so it has a file behind it and an
/// identity that does not depend on the clock. See `NoteDeletionTests`.
private func note(_ title: String) -> Note {
    var note = Note()
    note.title = title
    note.fileURL = URL(fileURLWithPath: "/tmp/murmur-test/\(title).md")
    return note
}

@Test func aSelectionResolvesToTheNotesItNames() {
    let all = [note("one"), note("two"), note("three")]
    let picked = NoteSelection.notes(for: [all[0].id, all[2].id], in: all)
    #expect(picked.map(\.title) == ["one", "three"])
}

@Test func theNotesComeBackInTheOrderTheListHasThem() {
    // Not the order they were ticked in, and not a set's arbitrary one. This is what a
    // confirmation reads out.
    let all = [note("a"), note("b"), note("c")]
    let picked = NoteSelection.notes(for: Set(all.map(\.id)), in: all)
    #expect(picked.map(\.title) == ["a", "b", "c"])
}

@Test func anIdentifierThatNamesNothingIsIgnored() {
    let all = [note("one")]
    #expect(NoteSelection.notes(for: ["/tmp/murmur-test/gone.md"], in: all).isEmpty)
}

@Test func pruningDropsWhatTheListNoLongerHas() {
    // What happens after a delete, or after stepping into a folder: the rows change and
    // the ticks have to change with them, or the count on the button lies.
    let all = [note("one"), note("two")]
    let pruned = NoteSelection.pruned([all[0].id, "/tmp/murmur-test/gone.md"], to: all)
    #expect(pruned == [all[0].id])
}

@Test func pruningKeepsEverythingStillThere() {
    let all = [note("one"), note("two")]
    #expect(NoteSelection.pruned(Set(all.map(\.id)), to: all) == Set(all.map(\.id)))
}

@Test func pruningAnEmptyListLeavesNothingTicked() {
    #expect(NoteSelection.pruned([note("one").id], to: []).isEmpty)
}

@Test func everythingIsSelectedOnlyWhenItReallyIs() {
    let all = [note("one"), note("two")]
    #expect(NoteSelection.isEverything(Set(all.map(\.id)), of: all))
    #expect(!NoteSelection.isEverything([all[0].id], of: all))
    #expect(!NoteSelection.isEverything([], of: all))
}

@Test func anEmptyListIsNotEverythingSelected() {
    // Otherwise a Select all button on an empty folder offers to deselect nothing.
    #expect(!NoteSelection.isEverything([], of: []))
}

@Test func aPrunedSelectionAlwaysResolvesToAsManyNotesAsItNames() {
    // The property the count on the Delete button depends on.
    let all = [note("one"), note("two"), note("three")]
    let ids: Set<String> = [all[0].id, all[1].id, "/tmp/murmur-test/gone.md"]
    let pruned = NoteSelection.pruned(ids, to: all)
    #expect(NoteSelection.notes(for: pruned, in: all).count == pruned.count)
}

@Test func oneNoteIsSingular() {
    #expect(NoteSelection.noteCount(1) == "1 note")
}

@Test func anythingOtherThanOneIsPlural() {
    #expect(NoteSelection.noteCount(0) == "0 notes")
    #expect(NoteSelection.noteCount(2) == "2 notes")
    #expect(NoteSelection.noteCount(11) == "11 notes")
}
