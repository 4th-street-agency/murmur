import Foundation
import Testing
@testable import Refinery

private func capitalised(_ text: String) -> String { CapitalisationRule.apply(text) }

@Test func theFirstLetterOfATakeIsRaised() {
    #expect(capitalised("hello there") == "Hello there")
}

@Test func everySentenceAfterAFullStopIsRaised() {
    #expect(capitalised("first one. second one. third") == "First one. Second one. Third")
}

@Test func questionsAndExclamationsEndASentenceToo() {
    #expect(capitalised("ready? yes! go") == "Ready? Yes! Go")
}

@Test func aNewLineStartsASentence() {
    #expect(capitalised("thanks\nisaac") == "Thanks\nIsaac")
}

@Test func aCommaDoesNotStartASentence() {
    #expect(capitalised("first, second") == "First, second")
}

@Test func textThatIsAlreadyCapitalisedIsUnchanged() {
    // The property that makes this safe to leave on whatever the recogniser does.
    let already = "First one. Second one."
    #expect(capitalised(already) == already)
}

@Test func nothingIsEverLowered() {
    #expect(capitalised("iPhone and macOS") == "IPhone and macOS")
}

@Test func applyingItTwiceChangesNothingFurther() {
    let once = capitalised("hello. there")
    #expect(capitalised(once) == once)
}

@Test func anOpeningQuoteDoesNotConsumeTheCapital() {
    #expect(capitalised("\"hello\" he said") == "\"Hello\" he said")
}

@Test func theStandalonePronounIsRaised() {
    #expect(capitalised("so i think i will") == "So I think I will")
}

@Test func theLetterInsideAWordIsNotTouched() {
    #expect(capitalised("wifi is in the middle") == "Wifi is in the middle")
}

@Test func anAbbreviationEndingInIIsLeftAlone() {
    // "i.e." must not become "I.e."
    #expect(capitalised("use it i.e. now").contains("i.e."))
}

@Test func capitalisingEmptyTextIsUntouched() {
    #expect(capitalised("") == "")
}

@Test func aTakeWithNoLettersIsUntouched() {
    #expect(capitalised("123 456") == "123 456")
}
