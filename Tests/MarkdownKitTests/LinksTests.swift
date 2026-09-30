import Foundation
import Testing

@testable import MarkdownKit

@Suite struct LinksTests {
    // MARK: bare addresses

    @Test func aBareAddressIsItsOwnLabel() throws {
        let link = try #require(MarkdownSyntax.links(in: "See https://example.com now").first)
        #expect(link.url == "https://example.com")
        #expect(link.range == NSRange(location: 4, length: 19))
        #expect(link.visible == link.range)
        #expect(link.hidden.isEmpty)
    }

    @Test(arguments: [
        "http://example.com", "https://example.com/a/b?c=d#e",
    ])
    func schemesThatAreAddresses(_ address: String) throws {
        let link = try #require(MarkdownSyntax.links(in: "go \(address) ok").first)
        #expect(link.url == address)
    }

    @Test func aWwwAddressIsGivenTheSchemeItIsMissing() throws {
        let link = try #require(MarkdownSyntax.links(in: "see www.example.com ok").first)
        #expect(link.url == "https://www.example.com")
    }

    /// The word on its own is not somewhere to go, which is the whole reason `www.` has to
    /// be followed by a real domain before it counts.
    @Test(arguments: ["talk about www. later", "www.", "the www of it"])
    func wwwWithoutADomainIsNotALink(_ line: String) {
        #expect(MarkdownSyntax.links(in: line).isEmpty)
    }

    @Test func ordinaryWordsAreNotLinks() {
        #expect(MarkdownSyntax.links(in: "a normal line with no address in it").isEmpty)
    }

    // MARK: where the address stops

    @Test(arguments: [".", ",", ";", ":", "!", "?"])
    func punctuationEndingTheSentenceIsNotPartOfTheAddress(_ mark: String) throws {
        let link = try #require(MarkdownSyntax.links(in: "read https://example.com\(mark)").first)
        #expect(link.url == "https://example.com")
    }

    @Test func aBracketTheSentenceOpenedIsLeftToTheSentence() throws {
        let link = try #require(MarkdownSyntax.links(in: "(see https://example.com)").first)
        #expect(link.url == "https://example.com")
    }

    /// And the other way about: brackets the address opened belong to it, or every
    /// Wikipedia title with a disambiguation would break at the bracket.
    @Test func bracketsTheAddressOpenedAreKept() throws {
        let address = "https://en.wikipedia.org/wiki/Murmur_(album)"
        let link = try #require(MarkdownSyntax.links(in: "see \(address) ok").first)
        #expect(link.url == address)
    }

    // MARK: labelled

    @Test func aLabelledLinkShowsTheLabelAndHidesTheRest() throws {
        let line = "See [the issue](https://example.com/312) today"
        let link = try #require(MarkdownSyntax.links(in: line).first)
        #expect(link.url == "https://example.com/312")
        #expect((line as NSString).substring(with: link.visible) == "the issue")
        #expect(link.hidden.map { (line as NSString).substring(with: $0) } == ["[", "](https://example.com/312)"])
    }

    @Test func aLabelledLinkMayHaveBracketsInItsAddress() throws {
        let link = try #require(
            MarkdownSyntax.links(in: "[album](https://en.wikipedia.org/wiki/Murmur_(album))").first)
        #expect(link.url == "https://en.wikipedia.org/wiki/Murmur_(album)")
    }

    /// One address, one thing to click. Finding the bare address inside a labelled link as
    /// well would style the same characters twice and leave two links on top of each other.
    @Test func theAddressInsideALabelIsNotAlsoFoundOnItsOwn() {
        #expect(MarkdownSyntax.links(in: "[issue](https://example.com)").count == 1)
    }

    /// A label with nothing in it would collapse to nothing at all, and a link you cannot
    /// see is a link you cannot click. So the brackets stay visible and the address inside
    /// them, which is now ordinary visible text, is what becomes the link.
    @Test func aLabelWithNoTextLeavesTheAddressItselfToClick() throws {
        let link = try #require(MarkdownSyntax.links(in: "[](https://example.com)").first)
        #expect(link.url == "https://example.com")
        #expect(link.hidden.isEmpty)
    }

    @Test func bothShapesOnOneLineComeBackInOrder() throws {
        let found = MarkdownSyntax.links(in: "[one](https://a.com) then https://b.com")
        #expect(found.count == 2)
        #expect(found.map(\.url) == ["https://a.com", "https://b.com"])
    }

    // MARK: finding what was clicked

    @Test func aClickFindsTheLinkOnItsOwnLine() throws {
        let note = "# Title\n\nSee [the issue](https://example.com) today\n\nmore"
        let caret = (note as NSString).range(of: "the issue").location + 2
        let link = try #require(MarkdownSyntax.link(in: note, at: caret))
        #expect(link.url == "https://example.com")
        #expect((note as NSString).substring(with: link.visible) == "the issue")
    }

    @Test func aClickOutsideAnyLinkFindsNothing() {
        let note = "See [the issue](https://example.com) today"
        #expect(MarkdownSyntax.link(in: note, at: 0) == nil)
        #expect(MarkdownSyntax.link(in: note, at: (note as NSString).length) == nil)
    }

    /// The address takes no room on screen, so a click can never have landed in it. Saying
    /// one did would open a link the reader did not point at.
    @Test func aClickInTheCollapsedAddressFindsNothing() {
        let note = "See [the issue](https://example.com) today"
        let inAddress = (note as NSString).range(of: "https://example.com").location + 3
        #expect(MarkdownSyntax.link(in: note, at: inAddress) == nil)
    }
}

@Suite struct OpenableTests {
    @Test(arguments: [
        "https://example.com", "http://example.com/a?b=c", "mailto:isaac@example.com",
    ])
    func addressesANoteMayOpen(_ url: String) {
        #expect(MarkdownSyntax.openable(url) != nil)
    }

    /// A note is not only written in this app. One arriving through the MCP or a sync can
    /// say anything, so the scheme is checked rather than trusted.
    @Test(arguments: [
        "file:///etc/passwd", "javascript:alert(1)", "x-some-app://do/something",
        "ftp://example.com", "https://", "mailto:notanaddress", "just some words",
    ])
    func addressesItMayNot(_ url: String) {
        #expect(MarkdownSyntax.openable(url) == nil)
    }
}
