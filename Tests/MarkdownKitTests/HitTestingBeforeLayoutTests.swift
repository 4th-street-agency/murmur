#if os(macOS)
import AppKit
import Testing

@testable import MarkdownKit

/// Clicking around a note that has not been laid out yet.
///
/// Every other test in this file's neighbourhood lays the text out first, which is why
/// none of them caught this: the app crashed on opening any note holding an address, and
/// meeting notes nearly always hold one. Hit testing runs inside the display cycle, before
/// the first layout pass, and asking the layout manager where anything is at that moment
/// walks off the end of an empty list of line fragments and throws `NSRangeException`.
///
/// There is nothing to assert. Reaching the end of the test is the assertion, because the
/// failure is an uncaught Objective-C exception that takes the process with it.
@MainActor
@Suite struct HitTestingBeforeLayoutTests {
    private func clickAllOver(_ text: String, links: Bool = true, boxes: Bool = true) {
        let scroll = NSTextView.scrollableTextView()
        guard let textView = scroll.documentView as? NSTextView else { return }
        textView.isRichText = false
        MarkdownStyler.takeOverLinkPainting(of: textView)
        textView.string = text
        MarkdownStyler.apply(to: textView.textStorage!, baseFont: .systemFont(ofSize: 14))

        let decorations = MarkdownDecorationView(frame: textView.bounds)
        decorations.textView = textView
        decorations.autoresizingMask = [.width, .height]
        if boxes { decorations.decorations = MarkdownStyler.decorations(in: text) }
        if links { decorations.links = MarkdownStyler.links(in: text) }
        textView.addSubview(decorations)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 220),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView?.addSubview(scroll)
        scroll.frame = window.contentView!.bounds

        // Deliberately no `ensureLayout`. This is the note the instant it opens, which is
        // when AppKit hit tests it to decide what the cursor should be.
        for y in stride(from: CGFloat(1), to: 215, by: 7) {
            for x in stride(from: CGFloat(1), to: 415, by: 11) {
                _ = window.contentView?.hitTest(NSPoint(x: x, y: y))
            }
        }
    }

    @Test func aNoteWithABareAddress() {
        clickAllOver("Call at 3. Join at https://meet.example.com/abc-defg-hij today.")
    }

    @Test func aNoteWithALabelledLink() {
        clickAllOver("See [the proposal](https://example.com/a/long/path) before Friday.")
    }

    @Test func aNoteWithBoxesAndAddressesTogether() {
        clickAllOver("""
        # Follow-up
        - [ ] send www.example.com the invoice
        - [x] read https://example.com/notes
        Plain line with no address at all.
        ---
        [label](https://example.com) at the end
        """)
    }

    @Test func aNoteWithNothingSpecialInIt() {
        clickAllOver("just some ordinary words\nand a second line of them")
    }

    @Test func anEmptyNote() {
        clickAllOver("")
    }
}
#endif
