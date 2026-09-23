import Foundation
import Testing
@testable import MurmurCore

/// The tidied text goes straight into whatever the user was typing in, so the question is
/// not whether the model tried, it is whether the answer is safe to type.
private let spoken = "so i think we should um ship the thing on friday if the tests pass"

@Test func aTidiedSentenceIsAccepted() {
    let tidied = "So I think we should ship the thing on Friday if the tests pass."
    #expect(TidyGuard.accept(tidied, replacing: spoken) == tidied)
}

@Test func surroundingWhitespaceIsTrimmed() {
    #expect(TidyGuard.accept("  \n\(spoken)\n  ", replacing: spoken) == spoken)
}

@Test func nothingIsRefused() {
    // Typing nothing where a sentence was dictated is the worst outcome available.
    #expect(TidyGuard.accept("", replacing: spoken) == nil)
    #expect(TidyGuard.accept("   \n ", replacing: spoken) == nil)
}

@Test func aSummaryIsRefused() {
    // The failure that matters: asked to tidy, the model answers or summarises instead.
    #expect(TidyGuard.accept("Ship Friday.", replacing: spoken) == nil)
}

@Test func anAnswerToTheSentenceIsRefused() {
    #expect(TidyGuard.accept("Sounds good!", replacing: spoken) == nil)
}

@Test func anEssayIsRefused() {
    let essay = String(repeating: "The speaker is proposing a Friday release. ", count: 10)
    #expect(TidyGuard.accept(essay, replacing: spoken) == nil)
}

@Test func aSlightlyLongerTidyIsFine() {
    // Punctuation and expanded contractions make text a little longer, not much.
    let tidied = "So, I think we should ship the thing on Friday, if the tests pass."
    #expect(TidyGuard.accept(tidied, replacing: spoken) == tidied)
}

@Test func aShortTakeIsNotPunishedForBeingShort() {
    // The halving rule is proportional, so a two-word take still works.
    #expect(TidyGuard.accept("On my way.", replacing: "on my way") == "On my way.")
}
