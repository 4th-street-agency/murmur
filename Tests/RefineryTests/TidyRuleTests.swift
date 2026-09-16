import Testing
@testable import Refinery

struct TidyRuleTests {
    @Test func itCollapsesRepeatedSpaces() {
        #expect(TidyRule.apply("two  spaces   here") == "two spaces here")
    }

    @Test func itRemovesSpaceBeforePunctuation() {
        #expect(TidyRule.apply("a sentence .") == "a sentence.")
        #expect(TidyRule.apply("wait , then go") == "wait, then go")
    }

    @Test func itTrimsTheEnds() {
        #expect(TidyRule.apply("  padded  ") == "padded")
    }

    /// Blank lines at the very start or end are stripped along with plain spaces: a take
    /// should never begin or end with an empty line.
    @Test func itTrimsLeadingAndTrailingBlankLines() {
        #expect(TidyRule.apply("\n\nHello\n\n") == "Hello")
    }

    /// Newlines are content, not whitespace to collapse: a snippet expansion can contain
    /// them deliberately, such as a signature block.
    ///
    /// The blank line is the point. With a `\s{2,}` pattern the two newlines collapse into
    /// a single space; only a pattern restricted to spaces and tabs leaves them alone.
    @Test func itPreservesNewlines() {
        #expect(TidyRule.apply("Best,\nIsaac") == "Best,\nIsaac")
        #expect(TidyRule.apply("Best,\n\nIsaac") == "Best,\n\nIsaac")
    }

    @Test func itLeavesCleanTextAlone() {
        #expect(TidyRule.apply("already clean.") == "already clean.")
    }

    @Test func itHandlesEmptyAndWhitespaceOnlyInput() {
        #expect(TidyRule.apply("") == "")
        #expect(TidyRule.apply("   ") == "")
    }

    @Test func itDoesNotBreakDecimalsOrEllipses() {
        #expect(TidyRule.apply("costs 1.50 today") == "costs 1.50 today")
        // The punctuation rule strips the space before the ellipsis's first "." like any
        // other space-before-punctuation, joining the ellipsis to the preceding word. The
        // three dots themselves are never separated or altered.
        #expect(TidyRule.apply("wait ... then go") == "wait... then go")
    }
}
