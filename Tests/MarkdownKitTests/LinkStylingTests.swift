#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Foundation
import Testing

@testable import MarkdownKit

@Suite struct LinkStylingTests {
    private let font = PlatformFont.systemFont(ofSize: 15)

    private func styled(_ text: String) -> NSTextStorage {
        let storage = NSTextStorage(string: text)
        MarkdownStyler.apply(to: storage, baseFont: font)
        return storage
    }

    private func url(in storage: NSTextStorage, at index: Int) -> URL? {
        storage.attribute(.link, at: index, effectiveRange: nil) as? URL
    }

    @Test func aBareAddressIsPaintedAsSomethingToClick() {
        let storage = styled("see https://example.com now")
        #expect(url(in: storage, at: 6) == URL(string: "https://example.com"))
        #expect(storage.attribute(.foregroundColor, at: 6, effectiveRange: nil) as? PlatformColor
            == PlatformInk.link)
        #expect(storage.attribute(.underlineStyle, at: 6, effectiveRange: nil) as? Int
            == NSUnderlineStyle.single.rawValue)
    }

    @Test func wordsEitherSideAreLeftAlone() {
        let storage = styled("see https://example.com now")
        #expect(url(in: storage, at: 1) == nil)
        #expect(url(in: storage, at: 25) == nil)
    }

    @Test func aLabelledLinkPaintsTheLabelAndShrinksTheRest() throws {
        let text = "See [the issue](https://example.com/312) today"
        let storage = styled(text)
        let label = (text as NSString).range(of: "the issue")
        #expect(url(in: storage, at: label.location) == URL(string: "https://example.com/312"))

        let address = (text as NSString).range(of: "https://example.com/312")
        let hidden = try #require(
            storage.attribute(.font, at: address.location, effectiveRange: nil) as? PlatformFont)
        #expect(hidden.pointSize == MarkdownStyler.collapsed)
        #expect(storage.attribute(.foregroundColor, at: address.location, effectiveRange: nil)
            as? PlatformColor == PlatformColor.clear)
    }

    /// An address that cannot be opened is not dressed up as one, because underlining
    /// something in link blue that does nothing when clicked is worse than leaving it be.
    @Test func somethingThatIsNotAnAddressIsNotPainted() {
        let storage = styled("see htps:/typo now")
        #expect(url(in: storage, at: 6) == nil)
    }

    /// Both of these return before the inline rules run, which is why the link pass sits
    /// outside them. A to-do with a link in it is an ordinary way to write a note.
    @Test func aLinkInsideAToDoIsStillALink() {
        let text = "- [ ] read https://example.com"
        let storage = styled(text)
        #expect(url(in: storage, at: (text as NSString).range(of: "https").location)
            == URL(string: "https://example.com"))
    }

    @Test func aLinkInsideAHeadingKeepsTheHeadingsSize() throws {
        let text = "# See https://example.com"
        let storage = styled(text)
        let at = (text as NSString).range(of: "https").location
        #expect(url(in: storage, at: at) == URL(string: "https://example.com"))
        let font = try #require(storage.attribute(.font, at: at, effectiveRange: nil) as? PlatformFont)
        #expect(font.pointSize == 26)
    }

    /// Editing the address away takes the link with it. Attributes are replaced rather
    /// than added to on each pass, and this is the test that says so.
    @Test func breakingTheAddressUnpaintsIt() {
        let storage = styled("see https://example.com")
        let scheme = (storage.string as NSString).range(of: "https")
        storage.replaceCharacters(in: scheme, with: "hxxps")
        MarkdownStyler.apply(to: storage, baseFont: font, edited: scheme)
        #expect(url(in: storage, at: 6) == nil)
        #expect(storage.attribute(.underlineStyle, at: 6, effectiveRange: nil) == nil)
    }
}

#if os(macOS)
/// What the hiding actually buys, in points on a line.
///
/// Clearing the colour, which is how a heading's `##` is hidden, leaves the characters
/// their full width, and a hidden address would sit in the line as a gap the length of
/// itself. This is the measurement that says shrinking them does not.
@MainActor
@Suite struct LinkWidthTests {
    private func width(of text: String) -> CGFloat {
        let storage = NSTextStorage(string: text)
        MarkdownStyler.apply(to: storage, baseFont: .systemFont(ofSize: 15))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 100_000, height: 100_000))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        return layout.usedRect(for: container).width
    }

    @Test func aLabelledLinkTakesTheRoomOfItsLabel() {
        let shown = width(of: "See [the issue](https://example.com/a/very/long/path) today")
        let ideal = width(of: "See the issue today")
        #expect(abs(shown - ideal) < 2)
    }

    /// And the check that the measurement above means anything: the same characters laid
    /// out without the styler really are much wider, so the test above passing is not an
    /// accident of the two lines being the same length to begin with.
    @Test func theSameCharactersUnstyledAreFarWider() {
        let text = "See [the issue](https://example.com/a/very/long/path) today"
        let storage = NSTextStorage(string: text)
        storage.addAttribute(
            .font, value: PlatformFont.systemFont(ofSize: 15),
            range: NSRange(location: 0, length: storage.length))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 100_000, height: 100_000))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)

        #expect(layout.usedRect(for: container).width > width(of: "See the issue today") * 2)
    }
}
#endif

@Suite struct UnsafeLinkStylingTests {
    /// Refused addresses keep their brackets on screen. Collapsing them would leave a note
    /// showing plain words that quietly carry somewhere it will not go.
    @Test func anAddressTheNoteMayNotOpenIsNotPaintedOrHidden() throws {
        let text = "See [the file](file:///etc/passwd) now"
        let storage = NSTextStorage(string: text)
        MarkdownStyler.apply(to: storage, baseFont: PlatformFont.systemFont(ofSize: 15))
        let label = (text as NSString).range(of: "the file")
        #expect(storage.attribute(.link, at: label.location, effectiveRange: nil) == nil)

        let bracket = (text as NSString).range(of: "[")
        let font = try #require(
            storage.attribute(.font, at: bracket.location, effectiveRange: nil) as? PlatformFont)
        #expect(font.pointSize == 15)
    }
}

@Suite struct FinishedToDoLinkTests {
    private func styled(_ text: String) -> NSTextStorage {
        let storage = NSTextStorage(string: text)
        MarkdownStyler.apply(to: storage, baseFont: PlatformFont.systemFont(ofSize: 15))
        return storage
    }

    /// A ticked line is grey and struck through, and a link painted blue inside it made the
    /// one bright thing on the line the part that was done with.
    @Test func aLinkOnAFinishedToDoIsNotPaintedOverTheFinishedLook() {
        let text = "- [x] read https://example.com"
        let storage = styled(text)
        let at = (text as NSString).range(of: "https").location
        #expect(storage.attribute(.foregroundColor, at: at, effectiveRange: nil) as? PlatformColor
            == PlatformInk.tertiary)
        #expect(storage.attribute(.strikethroughStyle, at: at, effectiveRange: nil) != nil)
    }

    /// It is still a link. Only its paint changed.
    @Test func aLinkOnAFinishedToDoCanStillBeClicked() {
        let text = "- [x] read https://example.com"
        let at = (text as NSString).range(of: "https").location
        #expect(styled(text).attribute(.link, at: at, effectiveRange: nil) as? URL
            == URL(string: "https://example.com"))
    }

    /// And unticking it brings the colour back, so the two states really do differ.
    @Test func theSameLineUntickedIsPaintedAsALink() {
        let text = "- [ ] read https://example.com"
        let at = (text as NSString).range(of: "https").location
        #expect(styled(text).attribute(.foregroundColor, at: at, effectiveRange: nil)
            as? PlatformColor == PlatformInk.link)
    }
}
