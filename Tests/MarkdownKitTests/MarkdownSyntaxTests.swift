#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Foundation
import Testing
@testable import MarkdownKit

// MARK: - Headings

@Test func headingsAreRecognisedByTheirMarker() {
    #expect(MarkdownSyntax.heading(of: "# Title")?.marker == "# ")
    #expect(MarkdownSyntax.heading(of: "## Section")?.marker == "## ")
    #expect(MarkdownSyntax.heading(of: "### Detail")?.marker == "### ")
}

@Test func eachLevelGetsItsOwnSize() {
    // These do not depend on list order: the trailing space in each marker is what keeps
    // them apart, which the `aHashWithoutASpace` case is really testing.
    #expect(MarkdownSyntax.heading(of: "### Detail")?.size == 16)
    #expect(MarkdownSyntax.heading(of: "## Section")?.size == 20)
    #expect(MarkdownSyntax.heading(of: "# Title")?.size == 26)
}

@Test func aHashWithoutASpaceIsNotAHeading() {
    // "#murmur" is a tag, and "#1" is a number. Neither is a heading.
    #expect(MarkdownSyntax.heading(of: "#murmur") == nil)
    #expect(MarkdownSyntax.heading(of: "#1 priority") == nil)
}

@Test func ordinaryTextIsNotAHeading() {
    #expect(MarkdownSyntax.heading(of: "Just a sentence.") == nil)
    #expect(MarkdownSyntax.heading(of: "") == nil)
    // A hash mid-line is not a heading either.
    #expect(MarkdownSyntax.heading(of: "see # 4 below") == nil)
}

@Test func bulletsAndQuotesAreRecognised() {
    #expect(MarkdownSyntax.isBullet("- a point"))
    #expect(MarkdownSyntax.isBullet("* a point"))
    #expect(!MarkdownSyntax.isBullet("-no space"))
    #expect(MarkdownSyntax.isQuote("> said the client"))
    #expect(!MarkdownSyntax.isQuote(">no space"))
}

// MARK: - The slash menu trigger

@Test func aSlashOnAnEmptyLineOpensTheMenu() {
    #expect(MarkdownSyntax.opensBlockMenu(in: "/", caret: 1))
    // The caret sits after the character just typed: 10 for "First line", 11 for the
    // newline, 12 once the slash is in.
    #expect(MarkdownSyntax.opensBlockMenu(in: "First line\n/", caret: 12))
}

@Test func aSlashAfterASpaceOpensTheMenu() {
    #expect(MarkdownSyntax.opensBlockMenu(in: "some text /", caret: 11))
}

@Test func aSlashInsideAWordDoesNot() {
    // The failure this prevents: every URL, date and file path opening a menu mid-word.
    #expect(!MarkdownSyntax.opensBlockMenu(in: "https:/", caret: 7))
    #expect(!MarkdownSyntax.opensBlockMenu(in: "23/", caret: 3))
    #expect(!MarkdownSyntax.opensBlockMenu(in: "and/or", caret: 4))
}

@Test func anythingOtherThanASlashDoesNot() {
    #expect(!MarkdownSyntax.opensBlockMenu(in: "hello", caret: 5))
    #expect(!MarkdownSyntax.opensBlockMenu(in: "", caret: 0))
}

@Test func aCaretPastTheTextIsRefusedRatherThanCrashing() {
    // The caret and the string arrive from different places, so they can disagree.
    #expect(!MarkdownSyntax.opensBlockMenu(in: "abc", caret: 99))
    #expect(!MarkdownSyntax.opensBlockMenu(in: "abc", caret: -1))
}

// MARK: - What the menu offers

@Test func everyBlockInsertsMarkdownThatTheStylerUnderstands() {
    // The menu and the renderer have to agree, or picking Heading 2 would insert
    // something that does not render as one.
    for block in MarkdownBlock.all where block.prefix.hasPrefix("#") {
        #expect(MarkdownSyntax.heading(of: block.prefix + "x") != nil,
                "\(block.name) inserts \(block.prefix), which does not style as a heading")
    }
    #expect(MarkdownSyntax.isBullet(MarkdownBlock.all.first { $0.name == "Bulleted list" }!.prefix + "x"))
    #expect(MarkdownSyntax.isQuote(MarkdownBlock.all.first { $0.name == "Quote" }!.prefix + "x"))
}

@Test func theMenuOffersPlainTextAsAWayBack() {
    // Choosing Text has to remove the marker, so its prefix is empty on purpose.
    #expect(MarkdownBlock.all.first?.name == "Text")
    #expect(MarkdownBlock.all.first?.prefix == "")
}

// MARK: - Filtering the slash menu

@Test func anEmptyQueryOffersEverything() {
    #expect(MarkdownBlock.matching("") == MarkdownBlock.all)
    #expect(MarkdownBlock.matching("   ") == MarkdownBlock.all)
}

@Test func typingNarrowsToWhatWasMeant() {
    let names = MarkdownBlock.matching("head").map(\.name)
    #expect(names == ["Heading 1", "Heading 2", "Heading 3"])
}

@Test func aPrefixMatchBeatsAMatchInTheMiddle() {
    // "list" is an alias of the bulleted list, so it matches from the start there, and it
    // appears in the middle of "Numbered list". Someone typing "list" means the first.
    let names = MarkdownBlock.matching("list").map(\.name)
    #expect(names == ["Bulleted list", "Numbered list"])
}

@Test func aliasesFindTheThingPeopleActuallySay() {
    #expect(MarkdownBlock.matching("h2").map(\.name) == ["Heading 2"])
    #expect(MarkdownBlock.matching("bullet").map(\.name) == ["Bulleted list"])
    #expect(MarkdownBlock.matching("todo").map(\.name) == ["To-do"])
    #expect(MarkdownBlock.matching("hr").map(\.name) == ["Divider"])
}

@Test func matchingIgnoresCase() {
    #expect(MarkdownBlock.matching("HEAD").map(\.name) == MarkdownBlock.matching("head").map(\.name))
}

@Test func nothingMatchingReturnsNothingRatherThanEverything() {
    // The menu has to be able to say it has no answer, or typing a word would silently
    // leave the full list on screen and Enter would insert whatever was at the top.
    #expect(MarkdownBlock.matching("zzz").isEmpty)
}

@Test func everyBlockHasSomethingToShowOnTheRight() {
    // Text is the only one with no Markdown to hint at, because its prefix is nothing.
    for block in MarkdownBlock.all where block.name != "Text" {
        #expect(!block.hint.isEmpty, "\(block.name) has no hint")
    }
}
