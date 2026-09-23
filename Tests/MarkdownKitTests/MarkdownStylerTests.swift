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

// MARK: - Checkboxes and rules

private func colour(of storage: NSTextStorage, at index: Int) -> PlatformColor? {
    storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? PlatformColor
}

private func isHidden(_ storage: NSTextStorage, at index: Int) -> Bool {
    colour(of: storage, at: index)?.cgColor.alpha == 0
}

@Test func aTodoMarkerIsHiddenSoTheBoxCanBeDrawnOverIt() {
    let storage = styled("- [ ] call the client")
    for index in 0..<5 { #expect(isHidden(storage, at: index)) }
    // The space and the words are not.
    #expect(!isHidden(storage, at: 5))
    #expect(!isHidden(storage, at: 6))
}

@Test func aFinishedTodoIsStruckThrough() {
    let storage = styled("- [x] done")
    let style = storage.attribute(.strikethroughStyle, at: 7, effectiveRange: nil) as? Int
    #expect(style == NSUnderlineStyle.single.rawValue)
}

@Test func anUnfinishedTodoIsNotStruckThrough() {
    let storage = styled("- [ ] not yet")
    #expect(storage.attribute(.strikethroughStyle, at: 7, effectiveRange: nil) == nil)
}

@Test func anOrdinaryBulletKeepsItsVisibleMarker() {
    // Dimmed, not hidden. There is nothing drawn over this one.
    let storage = styled("- a point")
    #expect(!isHidden(storage, at: 0))
}

@Test func aDividerIsHiddenAcrossTheWholeLine() {
    let storage = styled("---")
    for index in 0..<3 { #expect(isHidden(storage, at: index)) }
}

@Test func aDividerHidesOnlyItsOwnLine() {
    let storage = styled("above\n---\nbelow")
    #expect(!isHidden(storage, at: 0))
    #expect(isHidden(storage, at: 6))
    #expect(!isHidden(storage, at: 10))
}

@Test func everyHiddenRunHasSomethingDrawnOverIt() {
    // The two halves have to agree. A marker hidden with no decoration to cover it is a
    // blank line, which is the one failure that looks like data loss.
    let text = "# Heading\n- [ ] one\n- [x] two\n---\nbody\n- plain"
    let storage = styled(text)
    let covered = MarkdownStyler.decorations(in: text).reduce(into: IndexSet()) { set, decoration in
        switch decoration {
        case let .checkbox(range, _): set.insert(integersIn: Range(range)!)
        case let .rule(range): set.insert(integersIn: Range(range)!)
        }
    }
    for index in 0..<(text as NSString).length where isHidden(storage, at: index) {
        #expect(covered.contains(index), "character \(index) is hidden and undrawn")
    }
}

@Test func decorationsLandOnTheMarkersThemselves() {
    let text = "- [ ] one\n---"
    let found = MarkdownStyler.decorations(in: text)
    #expect(found == [.checkbox(NSRange(location: 0, length: 5), isDone: false),
                      .rule(NSRange(location: 10, length: 3))])
}

@Test func aNoteWithNothingToDrawAsksForNothing() {
    #expect(MarkdownStyler.decorations(in: "# Heading\nbody\n- plain").isEmpty)
}
