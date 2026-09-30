import Foundation
import Testing

@testable import MarkdownKit

/// Applies an edit the way the text views do, so a test reads as the text afterwards.
private func applying(_ edit: MarkdownEdit, to text: String) -> String {
    (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
}

@Suite struct LinkingEditTests {
    @Test func aSelectionBecomesTheLabel() throws {
        let text = "See the proposal today"
        let selection = (text as NSString).range(of: "the proposal")
        let edit = try #require(
            MarkdownEditing.linking("https://example.com", in: text, selection: selection))
        #expect(applying(edit, to: text) == "See [the proposal](https://example.com) today")
        #expect(edit.caret == selection.location + "[the proposal](https://example.com)".count)
    }

    @Test func nothingSelectedPutsTheAddressInOnItsOwn() throws {
        let text = "See  today"
        let edit = try #require(MarkdownEditing.linking(
            "https://example.com", in: text, selection: NSRange(location: 4, length: 0)))
        #expect(applying(edit, to: text) == "See https://example.com today")
        #expect(edit.caret == 4 + "https://example.com".count)
    }

    /// The brackets are collapsed on screen, so selecting a link means selecting the words
    /// a reader can see. Wrapping those again would nest a link inside a link.
    @Test func linkingInsideAnExistingLinkRepointsItInstead() throws {
        let text = "See [the proposal](https://old.com) today"
        let selection = (text as NSString).range(of: "the proposal")
        let edit = try #require(
            MarkdownEditing.linking("https://new.com", in: text, selection: selection))
        #expect(applying(edit, to: text) == "See [the proposal](https://new.com) today")
    }

    @Test func aCaretResingInsideAnExistingLinkRepointsItToo() throws {
        let text = "See [the proposal](https://old.com) today"
        let caret = (text as NSString).range(of: "the proposal").location + 3
        let edit = try #require(MarkdownEditing.linking(
            "https://new.com", in: text, selection: NSRange(location: caret, length: 0)))
        #expect(applying(edit, to: text) == "See [the proposal](https://new.com) today")
    }

    /// A bare address is its own label, so pointing it somewhere else replaces it. Keeping
    /// the old address as the new one's label would leave the note reading as a link to a
    /// place it no longer goes.
    @Test func repointingABareAddressReplacesIt() throws {
        let text = "See https://old.com today"
        let selection = (text as NSString).range(of: "https://old.com")
        let edit = try #require(
            MarkdownEditing.linking("https://new.com", in: text, selection: selection))
        #expect(applying(edit, to: text) == "See https://new.com today")
    }

    @Test func spacesInTheAddressAreEncodedRatherThanBreakingIt() throws {
        let text = "the file"
        let edit = try #require(MarkdownEditing.linking(
            "https://example.com/a file.pdf", in: text,
            selection: NSRange(location: 0, length: 8)))
        #expect(applying(edit, to: text) == "[the file](https://example.com/a%20file.pdf)")
    }

    /// And the round trip: what it wrote is read back as one link to the encoded address.
    @Test func whatItWritesIsReadBackAsALink() throws {
        let text = "the file"
        let edit = try #require(MarkdownEditing.linking(
            "https://example.com/a file.pdf", in: text,
            selection: NSRange(location: 0, length: 8)))
        let after = applying(edit, to: text)
        let link = try #require(MarkdownSyntax.links(in: after).first)
        #expect(link.url == "https://example.com/a%20file.pdf")
        #expect((after as NSString).substring(with: link.visible) == "the file")
    }

    @Test(arguments: ["", "   ", "\n"])
    func anEmptyAddressIsNotALink(_ url: String) {
        #expect(MarkdownEditing.linking(
            url, in: "words", selection: NSRange(location: 0, length: 5)) == nil)
    }

    /// A label is one line and holds no brackets. Rather than write a link that will not
    /// parse, this says no and lets the caller put the address in plainly.
    @Test(arguments: ["two\nlines", "a [bracket]"])
    func aSelectionThatCannotBeALabelIsRefused(_ text: String) {
        #expect(MarkdownEditing.linking(
            "https://example.com", in: text,
            selection: NSRange(location: 0, length: (text as NSString).length)) == nil)
    }

    @Test func aSelectionOutsideTheTextIsRefused() {
        #expect(MarkdownEditing.linking(
            "https://example.com", in: "short", selection: NSRange(location: 3, length: 99)) == nil)
    }
}
