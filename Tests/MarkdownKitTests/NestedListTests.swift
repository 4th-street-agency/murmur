#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Foundation
import Testing
@testable import MarkdownKit

// A list item indented under another is still a list item. The styler used to read only
// lines that began with the marker, so a nested bullet drew its dash in full ink and a
// nested to-do showed its brackets instead of a box.

private func styled(_ text: String) -> NSTextStorage {
    let storage = NSTextStorage(string: text)
    MarkdownStyler.apply(to: storage, baseFont: .systemFont(ofSize: 14))
    return storage
}

private func colour(_ storage: NSTextStorage, at index: Int) -> PlatformColor? {
    storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? PlatformColor
}

@Test func aNestedBulletIsDimmedLikeATopLevelOne() {
    let storage = styled("  - LED video walls")
    #expect(colour(storage, at: 2) == PlatformInk.tertiary)
    // The words are not.
    #expect(colour(storage, at: 4) != PlatformInk.tertiary)
}

@Test func aTabIndentedBulletIsDimmedToo() {
    let storage = styled("\t* item")
    #expect(colour(storage, at: 1) == PlatformInk.tertiary)
}

@Test func aNestedBulletCanStillBeBold() {
    let storage = styled("    - **loud** thing")
    let font = storage.attribute(.font, at: 8, effectiveRange: nil) as? PlatformFont
    #expect(font?.fontDescriptor.symbolicTraits.contains(.bold) == true)
}

@Test func anIndentedSentenceWithADashInsideIsNotABullet() {
    #expect(!MarkdownSyntax.isBullet("  well -  maybe"))
    #expect(!MarkdownSyntax.isBullet("  -no space"))
    #expect(MarkdownSyntax.isBullet("  - yes"))
}

@Test func aNestedTodoIsReadWithItsIndent() {
    let todo = MarkdownSyntax.todo(of: "  - [x] done")
    #expect(todo?.isDone == true)
    #expect(todo?.marker == "- [x]")
    #expect(todo?.indent == 2)
}

@Test func aNestedTodoHidesOnlyItsMarkerAndGetsABox() {
    let text = "  - [ ] call"
    let storage = styled(text)
    #expect(colour(storage, at: 0)?.cgColor.alpha != 0)
    for index in 2..<7 { #expect(colour(storage, at: index)?.cgColor.alpha == 0) }
    #expect(MarkdownStyler.decorations(in: text)
        == [.checkbox(NSRange(location: 2, length: 5), isDone: false)])
}

@Test func tickingANestedTodoChangesTheCharacterInItsBox() {
    let edit = MarkdownEditing.toggledBox(in: "a\n  - [ ] call", at: 6)
    #expect(edit?.range == NSRange(location: 7, length: 1))
    #expect(edit?.replacement == "x")
}
