import Foundation
import Testing

@testable import MarkdownKit

private func applying(_ edit: MarkdownEdit, to text: String) -> String {
    (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
}

@Suite struct UnlinkingEditTests {
    @Test func theWordsStayAndTheAddressGoes() throws {
        let text = "See [the proposal](https://example.com) today"
        let selection = (text as NSString).range(of: "the proposal")
        let edit = try #require(MarkdownEditing.unlinking(in: text, selection: selection))
        #expect(applying(edit, to: text) == "See the proposal today")
        #expect(edit.caret == 4 + "the proposal".count)
    }

    @Test func aCaretRestingInsideIsEnough() throws {
        let text = "See [the proposal](https://example.com) today"
        let caret = (text as NSString).range(of: "the proposal").location + 3
        let edit = try #require(
            MarkdownEditing.unlinking(in: text, selection: NSRange(location: caret, length: 0)))
        #expect(applying(edit, to: text) == "See the proposal today")
    }

    /// And what it leaves is not a link any more, which is the point of the whole thing.
    @Test func whatItLeavesIsNoLongerALink() throws {
        let text = "See [the proposal](https://example.com) today"
        let selection = (text as NSString).range(of: "the proposal")
        let edit = try #require(MarkdownEditing.unlinking(in: text, selection: selection))
        #expect(MarkdownSyntax.links(in: applying(edit, to: text)).isEmpty)
    }

    /// A bare address is its own label. There is no hidden part to take off, and removing
    /// the words would remove the address the note was keeping.
    @Test func aBareAddressHasNothingToUnlink() {
        let text = "See https://example.com today"
        let selection = (text as NSString).range(of: "https://example.com")
        #expect(MarkdownEditing.unlinking(in: text, selection: selection) == nil)
    }

    @Test func wordsThatAreNotALinkAreLeftAlone() {
        #expect(MarkdownEditing.unlinking(
            in: "just some words", selection: NSRange(location: 2, length: 4)) == nil)
    }

    @Test func aSelectionBesideALinkIsNotInsideIt() {
        let text = "See [the proposal](https://example.com) today"
        let after = (text as NSString).range(of: "today")
        #expect(MarkdownEditing.unlinking(in: text, selection: after) == nil)
    }

    @Test func aSelectionOutsideTheTextIsRefused() {
        #expect(MarkdownEditing.unlinking(
            in: "short", selection: NSRange(location: 2, length: 99)) == nil)
    }

    /// Linking and unlinking are a round trip, so nothing is lost by changing your mind.
    @Test func linkingThenUnlinkingGivesBackWhatWasThere() throws {
        let text = "See the proposal today"
        let selection = (text as NSString).range(of: "the proposal")
        let linked = applying(
            try #require(MarkdownEditing.linking("https://example.com", in: text, selection: selection)),
            to: text)
        // Selected again in the linked text, because the original range now starts on the
        // opening bracket, and a bracket is not somewhere a reader can put a caret.
        let words = (linked as NSString).range(of: "the proposal")
        let edit = try #require(MarkdownEditing.unlinking(in: linked, selection: words))
        #expect(applying(edit, to: linked) == text)
    }
}
