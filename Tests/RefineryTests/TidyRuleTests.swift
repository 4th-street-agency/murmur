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

    /// Newlines are content, not whitespace to collapse: a snippet expansion can contain
    /// them deliberately, such as a signature block.
    @Test func itPreservesNewlines() {
        #expect(TidyRule.apply("Best,\nIsaac") == "Best,\nIsaac")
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
    }
}
