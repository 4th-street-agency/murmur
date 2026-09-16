import Testing
@testable import Refinery

struct SnippetRuleTests {
    private let snippets = [
        SnippetEntry(cue: "my work email", expansion: "isaac@4thstreetagency.com"),
        SnippetEntry(cue: "sign off", expansion: "Best,\nIsaac"),
    ]

    @Test func itExpandsACueThatIsTheWholeTake() {
        #expect(SnippetRule.apply("my work email", snippets: snippets)
                == "isaac@4thstreetagency.com")
    }

    @Test func itExpandsACueInsideASentence() {
        #expect(SnippetRule.apply("send it to my work email please", snippets: snippets)
                == "send it to isaac@4thstreetagency.com please")
    }

    @Test func itIsCaseInsensitiveOnTheCue() {
        #expect(SnippetRule.apply("My Work Email", snippets: snippets)
                == "isaac@4thstreetagency.com")
    }

    /// A cue must be a complete phrase. Expanding inside a longer word would corrupt text
    /// the user never meant as a cue.
    @Test func itDoesNotExpandAPartialWordMatch() {
        #expect(SnippetRule.apply("my work emails bounced", snippets: snippets)
                == "my work emails bounced")
    }

    @Test func itExpandsMultilineText() {
        #expect(SnippetRule.apply("sign off", snippets: snippets) == "Best,\nIsaac")
    }

    @Test func itDoesNothingWithNoSnippets() {
        #expect(SnippetRule.apply("my work email", snippets: []) == "my work email")
    }

    @Test func itIgnoresAnEntryWithAnEmptyCue() {
        let bad = [SnippetEntry(cue: "", expansion: "XXX")]
        #expect(SnippetRule.apply("anything at all", snippets: bad) == "anything at all")
    }

    /// Overlapping cues: the longer one must win, or the short cue consumes part of it.
    ///
    /// The short expansion deliberately does not contain the word "email". An earlier
    /// version used "EMAIL", which the longer cue then still matched case-insensitively,
    /// so the test passed even with the sort removed and pinned nothing.
    @Test func theLongerCueWins() {
        let overlapping = [
            SnippetEntry(cue: "email", expansion: "e-mail"),
            SnippetEntry(cue: "my work email", expansion: "isaac@4thstreetagency.com"),
        ]
        #expect(SnippetRule.apply("my work email", snippets: overlapping)
                == "isaac@4thstreetagency.com")
    }

    /// An entry's expansion must never be re-matched by another entry. Applying entries
    /// one at a time over a mutable string produced "xy Z" here, silently corrupting the
    /// first entry's own output.
    @Test func oneEntrysReplacementIsNeverRewrittenByAnother() {
        let entries = [
            SnippetEntry(cue: "ab", expansion: "xy z"),
            SnippetEntry(cue: "z", expansion: "Z"),
        ]
        #expect(SnippetRule.apply("ab", snippets: entries) == "xy z")
    }
}
