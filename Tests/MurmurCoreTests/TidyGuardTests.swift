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

// MARK: - Words the speaker never said

/// The take that put a refusal into a note, as it was dictated and as it came back.
private let dictated = """
I would wait on that at least to start, because we already get good branded traffic and \
the click-through rate on that is healthy enough. I'm not worried about like capturing \
more of that, at least for now. So I would save that. The ad shouldn't stay to price \
floor. Bloom is more of a premium brand, so we're not competing on price, so I'm not \
trying to advertise us as competing on price, so that should stay out of ads.
"""

private let withRefusal = dictated + """
 I cannot fulfill this request. I am a foundation model developed by Apple, built into \
Apple Intelligence. I cannot access external tools like Google Keyword Planner or create \
slide decks for presentations.
"""

/// The defect, as a test. Every length rule waves this through: it is a tenth longer than
/// what was said, nowhere near half, nowhere near double.
@Test func aRefusalAppendedToTheTakeIsRefused() {
    #expect(TidyGuard.judge(withRefusal, replacing: dictated) == .rejected(.newContent))
}

/// And the proof that the length rules really could not catch it, so this test is earning
/// its place rather than restating one above.
@Test func theLengthRulesAloneWouldHaveAcceptedIt() {
    let spoken = dictated.count
    let returned = withRefusal.count
    #expect(returned >= spoken / 2)
    #expect(returned <= spoken * 2 + 40)
}

/// What a real tidy does, which must still pass: punctuation, casing, a dropped filler,
/// and one misheard word put right.
@Test func anOrdinaryTidyIsStillAccepted() {
    let spoken = "so i would save that the ad shouldnt stay to price floor like bloom is a premium brand"
    let tidied = "So I would save that. The ad shouldn't stay at the price floor. Bloom is a premium brand."
    #expect(TidyGuard.judge(tidied, replacing: spoken) == .accepted(tidied))
}

@Test func textThatComesBackAsItWentInIsUnchanged() {
    #expect(TidyGuard.judge("  \(dictated) ", replacing: dictated) == .unchanged)
}

/// A sign-off nobody dictated is the same failure in a smaller coat.
@Test func anInventedSignOffIsRefused() {
    let spoken = "tell the team the deck is ready and ask for comments by friday"
    let tidied = spoken + " Best regards, and please do not hesitate to reach out with any questions at all."
    #expect(TidyGuard.judge(tidied, replacing: spoken) == .rejected(.newContent))
}

/// Swapping a few misheard words is the job, and must not read as new content.
@Test func correctingMishearingsIsNotNewContent() {
    let spoken = "the ad shouldnt stay to price floor their not competing on price"
    let tidied = "The ad shouldn't stay at the price floor. They're not competing on price."
    #expect(TidyGuard.judge(tidied, replacing: spoken) == .accepted(tidied))
}

/// Common words reordered into a sentence nobody said still cannot align, which is the
/// point of aligning in order rather than counting which words appear.
@Test func familiarWordsInANewOrderAreStillNewContent() {
    let spoken = "i am not worried about that at least for now so i would save it"
    let tidied = spoken + " I am not able to do that for you, so I would not save it at all for now."
    #expect(TidyGuard.judge(tidied, replacing: spoken) == .rejected(.newContent))
}

/// The old rules still hold, now with a reason attached.
@Test func aSummaryIsStillTooShort() {
    #expect(TidyGuard.judge("Ship Friday.", replacing: dictated) == .rejected(.tooShort))
}

@Test func nothingAtAllIsStillRefused() {
    #expect(TidyGuard.judge("   \n ", replacing: dictated) == .rejected(.empty))
}
