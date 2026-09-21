import Foundation
import Testing
@testable import Intelligence

/// A suggested title goes straight into a note's name, and the name becomes a filename.
/// These are the shapes a model actually returns when asked for one.
private func clean(_ raw: String) -> String? {
    FoundationModelsSummarizer.cleanTitle(raw)
}

@Test func aPlainTitleComesBackUnchanged() {
    #expect(clean("Acme site visit") == "Acme site visit")
}

@Test func wrappingQuotesAreRemoved() {
    #expect(clean("\"Acme site visit\"") == "Acme site visit")
    #expect(clean("'Acme site visit'") == "Acme site visit")
    // Curly quotes are what a model actually tends to emit.
    #expect(clean("\u{201C}Acme site visit\u{201D}") == "Acme site visit")
}

@Test func aTrailingFullStopIsRemovedBecauseATitleIsNotASentence() {
    #expect(clean("Acme site visit.") == "Acme site visit")
    #expect(clean("Acme site visit...") == "Acme site visit")
}

@Test func onlyTheFirstLineIsUsed() {
    // Asked for a title, a model sometimes explains its choice underneath.
    #expect(clean("Acme site visit\n\nI chose this because the note is about Acme.")
        == "Acme site visit")
}

@Test func whitespaceIsTidied() {
    #expect(clean("  Acme   site  visit  ") == "Acme site visit")
    #expect(clean("\n\nAcme site visit\n") == "Acme site visit")
}

@Test func quotesAndAFullStopTogether() {
    #expect(clean("\u{201C}Acme site visit.\u{201D}") == "Acme site visit")
}

@Test func nothingUsableBecomesNilRatherThanAnEmptyTitle() {
    // An empty title would name the file after nothing, so it has to be refusable.
    #expect(clean("") == nil)
    #expect(clean("   ") == nil)
    #expect(clean("\"\"") == nil)
    #expect(clean("...") == nil)
}

@Test func aRunawayAnswerIsCutToSomethingAFilenameCanHold() {
    let long = String(repeating: "word ", count: 40)
    let cleaned = clean(long)
    #expect(cleaned != nil)
    #expect(cleaned!.count <= 60)
    // Cut, not emptied.
    #expect(cleaned!.hasPrefix("word"))
}
