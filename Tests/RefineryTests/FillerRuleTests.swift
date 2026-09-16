import Testing
@testable import Refinery

struct FillerRuleTests {
    private let fillers = RefinerySettings.defaultFillers

    @Test func itRemovesAFillerFromTheMiddleOfASentence() {
        #expect(FillerRule.apply("it can pull in the appropriate uh text", fillers: fillers)
                == "it can pull in the appropriate text")
    }

    /// The hard case. Removing a leading filler leaves an orphan comma and a lowercase
    /// first word, and a rule that only deletes the word produces ", so I think".
    @Test func itRepairsTheSentenceAfterRemovingALeadingFiller() {
        #expect(FillerRule.apply("Um, so I think", fillers: fillers) == "So I think")
    }

    @Test func itRemovesSeveralFillers() {
        #expect(FillerRule.apply("um uh yeah", fillers: fillers) == "yeah")
    }

    /// Capitalisation is restored only when it was there to begin with. Parakeet
    /// capitalises sentences, so a take starting "Um uh" must not come back lowercase.
    @Test func itRestoresCapitalisationItRemoved() {
        #expect(FillerRule.apply("Um uh yeah", fillers: fillers) == "Yeah")
    }

    /// Never empty a take. A take that is nothing but a filler is still the user's take.
    @Test func itLeavesATakeThatIsNothingButAFiller() {
        #expect(FillerRule.apply("uh", fillers: fillers) == "uh")
    }

    /// Substrings must not match: "umbrella" contains "um".
    @Test func itMatchesWholeWordsOnly() {
        #expect(FillerRule.apply("the umbrella is uhead", fillers: fillers)
                == "the umbrella is uhead")
    }

    @Test func itIsCaseInsensitive() {
        #expect(FillerRule.apply("well UH fine", fillers: fillers) == "well fine")
    }

    @Test func itDoesNothingWhenThereAreNoFillers() {
        #expect(FillerRule.apply("a clean sentence", fillers: []) == "a clean sentence")
    }

    @Test func itHandlesAnEmptyInput() {
        #expect(FillerRule.apply("", fillers: fillers) == "")
    }

    /// Whitespace belongs to the tidy rule, which runs later. A rule that reformats text
    /// it was not asked to touch is doing two jobs, and this one silently collapsed double
    /// spaces and trimmed the ends on every call.
    @Test func itLeavesWhitespaceAloneWhenNoFillerMatched() {
        #expect(FillerRule.apply("well  fine", fillers: fillers) == "well  fine")
        #expect(FillerRule.apply(" hello ", fillers: fillers) == " hello ")
    }

    /// The fix above must not simply skip rebuilding altogether: when a filler is actually
    /// removed, the words around it still need to be rejoined with single spaces.
    @Test func itCollapsesIrregularWhitespaceWhenAFillerIsRemoved() {
        #expect(FillerRule.apply("well  uh  fine", fillers: fillers) == "well fine")
    }
}
