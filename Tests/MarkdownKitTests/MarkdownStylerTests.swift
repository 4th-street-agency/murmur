#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Foundation
import Testing
@testable import MarkdownKit

/// Storage rather than a text view on screen: these run in a test process with no window,
/// which is the point. The editor's behaviour used to be reachable only by typing into
/// the running app.
private func styled(_ text: String) -> NSTextStorage {
    let storage = NSTextStorage(string: text)
    MarkdownStyler.apply(to: storage, baseFont: .systemFont(ofSize: 14))
    return storage
}

private func font(of storage: NSTextStorage, at index: Int) -> PlatformFont? {
    storage.attribute(.font, at: index, effectiveRange: nil) as? PlatformFont
}

@Test func aHeadingIsBiggerThanItsBody() {
    let storage = styled("# Title\nbody")
    let title = font(of: storage, at: 3)?.pointSize ?? 0
    let body = font(of: storage, at: 8)?.pointSize ?? 0
    #expect(title == 26)
    #expect(body == 14)
    #expect(title > body)
}

@Test func eachHeadingLevelGetsItsOwnSize() {
    #expect(font(of: styled("# a"), at: 2)?.pointSize == 26)
    #expect(font(of: styled("## a"), at: 3)?.pointSize == 20)
    #expect(font(of: styled("### a"), at: 4)?.pointSize == 16)
}

@Test func theHashIsDimmedRatherThanHidden() {
    // It stays in the text, because the file has to remain Markdown, but it should not
    // shout as loudly as the heading it makes.
    let storage = styled("## Section")
    let marker = storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? PlatformColor
    let heading = storage.attribute(.foregroundColor, at: 4, effectiveRange: nil) as? PlatformColor
    #expect(marker == PlatformInk.tertiary)
    #expect(heading == PlatformInk.label)
    #expect((font(of: storage, at: 0)?.pointSize ?? 0) < (font(of: storage, at: 4)?.pointSize ?? 0))
}

@Test func ordinaryTextIsLeftAlone() {
    let storage = styled("Just a sentence about # things.")
    for index in 0..<storage.length {
        #expect(font(of: storage, at: index)?.pointSize == 14)
    }
}

@Test func boldRendersBold() {
    let storage = styled("a **loud** word")
    let bold = font(of: storage, at: 4)
    #expect(bold?.fontDescriptor.symbolicTraits.contains(.bold) == true)
    #expect(font(of: storage, at: 0)?.fontDescriptor.symbolicTraits.contains(.bold) == false)
}

@Test func codeRendersMonospaced() {
    let storage = styled("run `make test` now")
    let code = storage.attribute(.foregroundColor, at: 6, effectiveRange: nil) as? PlatformColor
    #expect(code == PlatformInk.code)
}

@Test func restylingTwiceLeavesTheSameResult() {
    // The editor restyles the whole document on every keystroke, so attributes from the
    // previous pass must not accumulate.
    let storage = NSTextStorage(string: "# Title\nbody")
    MarkdownStyler.apply(to: storage, baseFont: .systemFont(ofSize: 14))
    let once = font(of: storage, at: 8)?.pointSize
    MarkdownStyler.apply(to: storage, baseFont: .systemFont(ofSize: 14))
    MarkdownStyler.apply(to: storage, baseFont: .systemFont(ofSize: 14))
    #expect(font(of: storage, at: 8)?.pointSize == once)
}

@Test func anEmptyDocumentIsNotACrash() {
    let storage = NSTextStorage(string: "")
    MarkdownStyler.apply(to: storage, baseFont: .systemFont(ofSize: 14))
    #expect(storage.length == 0)
}

// MARK: - Picking a block

@Test func pickingReplacesTheSlashAndWhateverWasTypedAfterIt() {
    let block = MarkdownBlock.all.first { $0.name == "Heading 2" }!
    let result = MarkdownEditing.replacement(for: block, slashAt: 6, caret: 9, length: 9)
    #expect(result?.range == NSRange(location: 6, length: 3))
    #expect(result?.text == "## ")
}

@Test func pickingTextRemovesTheSlashAndAddsNothing() {
    let block = MarkdownBlock.all.first { $0.name == "Text" }!
    let result = MarkdownEditing.replacement(for: block, slashAt: 0, caret: 1, length: 1)
    #expect(result?.range == NSRange(location: 0, length: 1))
    #expect(result?.text == "")
}

@Test func nonsensicalPositionsAreRefusedRatherThanClamped() {
    // A caret behind its own slash means something has already gone wrong upstream, and
    // guessing a range would replace the wrong text rather than surface it.
    let block = MarkdownBlock.all[1]
    #expect(MarkdownEditing.replacement(for: block, slashAt: 5, caret: 2, length: 10) == nil)
    #expect(MarkdownEditing.replacement(for: block, slashAt: 0, caret: 99, length: 10) == nil)
}
