import Foundation
import Testing
@testable import Vault

private let kickoff = Note(
    title: "Acme kickoff",
    thoughts: "Agreed the scope and the budget.",
    transcript: "We should ship in October.",
    tags: ["client", "billing"])

private let retro = Note(
    title: "Team retro",
    thoughts: "What went well.",
    summary: "### Overview\nThe release slipped.",
    tags: ["internal"])

private let bare = Note(title: "Untitled thoughts")

private let all = [kickoff, retro, bare]

@Test func anEmptyQueryReturnsEverythingUntouched() {
    #expect(NoteSearch.filter(all, query: "") == all)
    #expect(NoteSearch.filter(all, query: "   ") == all)
}

@Test func aKeywordSearchesTheWholeNoteNotJustTheTitle() {
    #expect(NoteSearch.filter(all, query: "budget").map(\.title) == ["Acme kickoff"])
    // Transcript and summary count too, which is the whole point of searching a note.
    #expect(NoteSearch.filter(all, query: "october").map(\.title) == ["Acme kickoff"])
    #expect(NoteSearch.filter(all, query: "slipped").map(\.title) == ["Team retro"])
}

@Test func searchIsCaseInsensitive() {
    #expect(NoteSearch.filter(all, query: "ACME").map(\.title) == ["Acme kickoff"])
    #expect(NoteSearch.filter(all, query: "AcMe").map(\.title) == ["Acme kickoff"])
}

@Test func severalWordsNarrowRatherThanWiden() {
    // Both terms are in the kickoff note; "retro" is not, so it must not come back.
    #expect(NoteSearch.filter(all, query: "acme budget").map(\.title) == ["Acme kickoff"])
    // A term nothing has removes everything, rather than being ignored.
    #expect(NoteSearch.filter(all, query: "acme unicorn").isEmpty)
}

@Test func aHashSearchesTagsOnly() {
    #expect(NoteSearch.filter(all, query: "#client").map(\.title) == ["Acme kickoff"])
    #expect(NoteSearch.filter(all, query: "#internal").map(\.title) == ["Team retro"])
    // "client" appears only as a tag, so the tag search and the plain search agree here,
    // but a word that is body text must NOT be found by a tag search.
    #expect(NoteSearch.filter(all, query: "#budget").isEmpty)
    #expect(NoteSearch.filter(all, query: "budget").map(\.title) == ["Acme kickoff"])
}

@Test func aTagMatchesOnItsPrefixSoItWorksWhileTyping() {
    #expect(NoteSearch.filter(all, query: "#cli").map(\.title) == ["Acme kickoff"])
    // Not the middle: "ient" is not how anyone looks for a tag.
    #expect(NoteSearch.filter(all, query: "#ient").isEmpty)
}

@Test func aLoneHashIsSomeoneMidWordAndHidesNothing() {
    #expect(NoteSearch.filter(all, query: "#") == all)
}

@Test func aTagSearchCombinesWithAKeyword() {
    #expect(NoteSearch.filter(all, query: "#client october").map(\.title) == ["Acme kickoff"])
    #expect(NoteSearch.filter(all, query: "#internal october").isEmpty)
}

@Test func aNoteWithNoTagsIsNeverReturnedByATagSearch() {
    #expect(!NoteSearch.filter(all, query: "#client").contains(bare))
}
