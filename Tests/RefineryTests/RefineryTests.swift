import Foundation
import MurmurCore
import Testing
@testable import Refinery

/// Destroys text the way decode-time boosting did, to prove the guard catches it.
private struct DestructiveNormalizer: TextNormalizing {
    func normalize(_ text: String) -> String { "X" }
}

private struct PassthroughNormalizer: TextNormalizing {
    func normalize(_ text: String) -> String { text }
}

struct RefineryTests {
    private func refinery(
        vocabulary: [VocabularyEntry] = [VocabularyEntry(spoken: "murmur", written: "Murmur")],
        snippets: [SnippetEntry] = [],
        itn: Bool = false,
        normalizer: (any TextNormalizing)? = nil,
        capitalises: Bool = true,
        punctuation: Bool = true
    ) -> Refinery {
        Refinery(
            settings: RefinerySettings(
                snippets: snippets,
                vocabulary: vocabulary,
                appliesInverseTextNormalization: itn,
                appliesSpokenPunctuation: punctuation,
                capitalisesSentences: capitalises
            ),
            normalizer: normalizer
        )
    }

    @Test func itAppliesEveryRuleInOrder() {
        let r = refinery(snippets: [SnippetEntry(cue: "my app", expansion: "murmur")])
        // snippet expands to "murmur", vocabulary then corrects it to "Murmur"
        #expect(r.refine("Um, ship my app  today") == "Ship Murmur today")
    }

    @Test func itLeavesCleanTextUnchanged() {
        #expect(refinery().refine("A clean sentence.") == "A clean sentence.")
    }

    /// The property the whole design rests on: refining twice changes nothing more.
    @Test func itIsIdempotent() {
        let r = refinery(snippets: [SnippetEntry(cue: "my app", expansion: "murmur")])
        for input in [
            "Um, ship my app today",
            "A clean sentence.",
            "murmur and murmur",
            "",
            "   ",
            "uh",
        ] {
            let once = r.refine(input)
            #expect(r.refine(once) == once, "not idempotent for \(input.debugDescription)")
        }
    }

    @Test func itNeverReturnsEmptyForNonEmptyInput() {
        let r = refinery()
        for input in ["uh", "um uh", "Hello.", "🎉", "a"] {
            #expect(!r.refine(input).isEmpty, "emptied \(input.debugDescription)")
        }
    }

    /// The guard exists because boosting turned "Let's ship murmur today" into
    /// "Let's Murmur" with full confidence. A stage that destroys content is discarded.
    @Test func theGuardDiscardsAStageThatDestroysTheText() {
        let r = refinery(itn: true, normalizer: DestructiveNormalizer())
        let out = r.outcome(for: "Let's ship murmur today and see how it reads")
        #expect(out.text != "X", "the destructive stage must be discarded")
        #expect(out.text.contains("Murmur"))
        #expect(out.guardTrips == 1)
    }

    /// The guard must not fire on correct filler removal, which legitimately shortens text.
    ///
    /// The input needs enough fillers to clear the guard's threshold by a margin. An
    /// earlier version used "Um uh yeah", which reduces 8 non-whitespace characters to 4:
    /// the guard fires only when after * 2 < before, so 8 < 8 is false and the test passed
    /// whether or not the filler stage was guarded.
    @Test func theGuardDoesNotFireOnCorrectFillerRemoval() {
        // Capitalisation off, so what is measured is the guard rather than the case of
        // the first letter afterwards.
        let out = refinery(vocabulary: [], capitalises: false).outcome(for: "um uh er ah yeah")
        #expect(out.text == "yeah")
        #expect(out.guardTrips == 0)
    }

    /// Tidy collapses whitespace, so a guard counting total characters instead of
    /// non-whitespace ones would read that as destruction and revert it.
    ///
    /// The padding has to be heavy enough to cross the threshold. An earlier version used
    /// "a  b  c  d", a 10-to-7 reduction that trips nothing under either counting rule.
    @Test func theGuardDoesNotFireOnPaddedWhitespace() {
        let padded = "a" + String(repeating: " ", count: 20) + "b"
        let out = refinery(vocabulary: [], capitalises: false).outcome(for: padded)
        #expect(out.text == "a b")
        #expect(out.guardTrips == 0)
    }

    @Test func itSkipsITNWhenTheSettingIsOff() {
        let r = refinery(itn: false, normalizer: DestructiveNormalizer())
        #expect(r.refine("Let's ship murmur today") == "Let's ship Murmur today")
    }

    @Test func itSkipsITNWhenNoNormalizerIsAvailable() {
        let r = refinery(itn: true, normalizer: nil)
        #expect(r.refine("Let's ship murmur today") == "Let's ship Murmur today")
    }

    @Test func itHandlesEmojiAndUnicodeWithoutCorruption() {
        let r = refinery(vocabulary: [])
        #expect(r.refine("Cafe\u{301} 🎉 done") == "Cafe\u{301} 🎉 done")
    }

    /// Speed is a product requirement: this runs on every take before the text is typed.
    @Test func itRefinesALongTakeInUnderFiveMilliseconds() {
        let r = refinery(
            vocabulary: (0..<50).map { VocabularyEntry(spoken: "term\($0)", written: "Term\($0)") },
            snippets: (0..<20).map { SnippetEntry(cue: "cue\($0)", expansion: "Expansion \($0)") },
            normalizer: PassthroughNormalizer()
        )
        let long = String(repeating: "this is a sentence with um some filler in it. ", count: 60)
        let started = ContinuousClock.now
        _ = r.refine(long)
        let elapsed = ContinuousClock.now - started
        #expect(elapsed < .milliseconds(5), "refine took \(elapsed)")
    }
}
