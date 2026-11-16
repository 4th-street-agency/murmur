#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Foundation
import Testing
@testable import MarkdownKit

/// Bold reads as bold, without the asterisks that make it.
///
/// They stay in the text, because the file has to remain Markdown, and are shrunk to
/// nothing the way a link's address is. Dimming them, the way a heading's `##` is dimmed,
/// was not enough: a bold `**` pair is two characters each side drawn in bold, and in a
/// line of notes it read as noise around the one phrase meant to stand out.
@Suite struct BoldMarkerTests {
    private func styled(_ text: String) -> NSTextStorage {
        let storage = NSTextStorage(string: text)
        MarkdownStyler.apply(to: storage, baseFont: .systemFont(ofSize: 14))
        return storage
    }

    private func size(_ storage: NSTextStorage, _ index: Int) -> CGFloat {
        (storage.attribute(.font, at: index, effectiveRange: nil) as? PlatformFont)?.pointSize ?? 0
    }

    private func isHidden(_ storage: NSTextStorage, _ index: Int) -> Bool {
        size(storage, index) == MarkdownStyler.collapsed
            && storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? PlatformColor
                == PlatformColor.clear
    }

    private func isBold(_ storage: NSTextStorage, _ index: Int) -> Bool {
        (storage.attribute(.font, at: index, effectiveRange: nil) as? PlatformFont)?
            .fontDescriptor.symbolicTraits.contains(.bold) == true
    }

    @Test func theAsterisksAroundBoldTakeNoRoom() {
        let storage = styled("a **loud** word")
        for index in [2, 3, 8, 9] { #expect(isHidden(storage, index), "index \(index)") }
        for index in 4...7 {
            #expect(isBold(storage, index))
            #expect(size(storage, index) == 14)
        }
        #expect(storage.string == "a **loud** word", "the file is still Markdown")
    }

    /// The case it was asked for: a bold question inside a list item.
    @Test func boldInsideAListItemHidesItsMarkersToo() {
        let line = "  - **how involved do they want to be?**"
        let storage = styled(line)
        let open = (line as NSString).range(of: "**").location
        let close = (line as NSString).range(of: "**", options: .backwards).location
        for index in [open, open + 1, close, close + 1] { #expect(isHidden(storage, index)) }
        #expect(isBold(storage, open + 2))
    }

    @Test func boldItalicHidesAllThreeEachSide() {
        let storage = styled("***both***")
        for index in [0, 1, 2, 7, 8, 9] { #expect(isHidden(storage, index), "index \(index)") }
        #expect(isBold(storage, 3))
    }

    /// Only bold was asked for. Italic keeps its markers, as before.
    @Test func italicMarkersAreLeftAsTheyWere() {
        let storage = styled("an *aside* here")
        #expect(!isHidden(storage, 3))
        #expect(size(storage, 3) == 14)
    }

    /// Half typed is not bold yet, so there is nothing to hide. Hiding the two asterisks
    /// someone has just typed would make it look as if the keys did nothing.
    @Test func anUnfinishedPairIsLeftAsTyped() {
        let storage = styled("**not yet")
        #expect(!isHidden(storage, 0))
        #expect(!isHidden(storage, 1))
    }

    /// Code shows what was typed, asterisks and all.
    @Test func asterisksInsideCodeStayVisible() {
        let storage = styled("run `a **b** c` now")
        #expect(!isHidden(storage, 7))
        #expect(!isHidden(storage, 8))
    }
}
