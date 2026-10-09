#if os(macOS)
import AppKit
import Testing

@testable import MarkdownKit

/// Where a wrapped list line starts.
///
/// A long item used to wrap back to the margin, putting its second line under the bullet
/// instead of under the sentence, where it read as a new item. These measure the drawn
/// position of the second line rather than the attribute that moves it, because the
/// attribute being present proves nothing about where the words land.
@MainActor
@Suite struct HangingIndentTests {
    private func laidOut(_ text: String, width: CGFloat = 320) -> NSTextView {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 300))
        view.isRichText = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.string = text
        MarkdownStyler.apply(to: view.textStorage!, baseFont: .systemFont(ofSize: 14))
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        return view
    }

    /// Where the character at `index` is drawn, left edge, in the text view.
    private func x(of index: Int, in view: NSTextView) -> CGFloat {
        let layout = view.layoutManager!
        let glyph = layout.glyphIndexForCharacter(at: index)
        let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return fragment.minX + layout.location(forGlyphAt: glyph).x
    }

    /// The character that begins the second drawn line of the text.
    private func firstIndexOnSecondLine(of view: NSTextView) -> Int {
        let layout = view.layoutManager!
        var starts: [Int] = []
        layout.enumerateLineFragments(
            forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)
        ) { _, _, _, glyphRange, _ in
            starts.append(layout.characterIndexForGlyph(at: glyphRange.location))
        }
        return starts.count > 1 ? starts[1] : 0
    }

    /// A long item, a short width, and the words after the marker to line up under.
    private func checkHangs(_ line: String, under firstWord: String) {
        let view = laidOut(line)
        let content = (line as NSString).range(of: firstWord).location
        let wrapped = firstIndexOnSecondLine(of: view)
        #expect(wrapped > content, "the line did not wrap, so this measures nothing")
        #expect(abs(x(of: wrapped, in: view) - x(of: content, in: view)) < 0.5,
                "a wrapped line starts where the words start")
    }

    @Test func aBulletsSecondLineStartsUnderItsWords() {
        checkHangs("- Commercial work: door types serviced, and insurance certificates.", under: "Commercial")
    }

    /// Past the box, not past the bullet. The `[ ]` is hidden under the checkbox drawn
    /// over it and still takes its full width.
    @Test func aToDosSecondLineStartsPastTheBox() {
        checkHangs("- [ ] New construction: the builder terms, and whether it is published.", under: "New")
    }

    @Test func aNumberedItemsSecondLineStartsUnderItsWords() {
        checkHangs("1. Financing: which jobs it covers, any minimum, and who underwrites it.", under: "Financing")
    }

    /// The indent counts too, or a nested item hangs under its parent's margin.
    @Test func aNestedItemHangsFromItsOwnMarker() {
        checkHangs("  - A nested one, long enough that it has to wrap onto a second line.", under: "A nested")
    }

    /// An ordinary paragraph is not a list and must not be indented at all.
    @Test func aPlainParagraphIsLeftAtTheMargin() {
        let line = "An ordinary sentence with no marker on it at all, long enough to wrap over."
        let view = laidOut(line)
        let wrapped = firstIndexOnSecondLine(of: view)
        #expect(wrapped > 0, "the line did not wrap, so this measures nothing")
        #expect(abs(x(of: wrapped, in: view) - x(of: 0, in: view)) < 0.5)
    }
}
#endif
