import Testing
@testable import Refinery

struct VocabularyRuleTests {
    private let vocabulary = [
        VocabularyEntry(spoken: "murmur", written: "Murmur"),
        VocabularyEntry(spoken: "four th street", written: "4th Street"),
        VocabularyEntry(spoken: "parakeet", written: "Parakeet"),
    ]

    /// The defect actually observed in the vault: every take wrote "murmur" lowercase.
    @Test func itCorrectsTheCaseOfAKnownTerm() {
        #expect(VocabularyRule.apply("Let's ship murmur today", vocabulary: vocabulary)
                == "Let's ship Murmur today")
    }

    @Test func itCorrectsAMultiWordTerm() {
        #expect(VocabularyRule.apply("the four th street team", vocabulary: vocabulary)
                == "the 4th Street team")
    }

    @Test func itMatchesWholeWordsOnly() {
        #expect(VocabularyRule.apply("murmuring quietly", vocabulary: vocabulary)
                == "murmuring quietly")
    }

    @Test func itCorrectsEveryOccurrence() {
        #expect(VocabularyRule.apply("murmur and murmur", vocabulary: vocabulary)
                == "Murmur and Murmur")
    }

    /// The property decode-time boosting lacked: substitution replaces a span and changes
    /// nothing else. Word count is invariant for single-word entries.
    @Test func itNeverDeletesOrReordersWords() {
        let input = "Let's test murmur today with parakeet running"
        let output = VocabularyRule.apply(input, vocabulary: vocabulary)
        #expect(output.split(separator: " ").count == input.split(separator: " ").count)
        #expect(output == "Let's test Murmur today with Parakeet running")
    }

    @Test func itDoesNothingWithNoVocabulary() {
        #expect(VocabularyRule.apply("murmur", vocabulary: []) == "murmur")
    }

    @Test func itIgnoresAnEntryWithAnEmptySpokenForm() {
        let bad = [VocabularyEntry(spoken: "", written: "XXX")]
        #expect(VocabularyRule.apply("untouched text", vocabulary: bad) == "untouched text")
    }

    @Test func itPreservesPunctuationAroundATerm() {
        #expect(VocabularyRule.apply("ship murmur, today", vocabulary: vocabulary)
                == "ship Murmur, today")
    }

    /// An entry's replacement must never be re-matched by another entry. Applying entries
    /// one at a time over a mutable string produced "xy Z" here, silently corrupting the
    /// first entry's own output.
    @Test func oneEntrysReplacementIsNeverRewrittenByAnother() {
        let entries = [
            VocabularyEntry(spoken: "ab", written: "xy z"),
            VocabularyEntry(spoken: "z", written: "Z"),
        ]
        #expect(VocabularyRule.apply("ab", vocabulary: entries) == "xy z")
    }
}
