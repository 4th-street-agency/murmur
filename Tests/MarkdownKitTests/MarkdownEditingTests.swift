import Foundation
import Testing
@testable import MarkdownKit

private func block(_ name: String) -> MarkdownBlock {
    MarkdownBlock.all.first { $0.name == name }!
}

/// Applies an edit, so a test can read the result rather than three numbers.
private func applied(_ edit: MarkdownEdit?, to text: String) -> String? {
    guard let edit else { return nil }
    return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
}

// MARK: - Applying a block to the caret's line

@Test func aBlockPrefixesTheLineTheCaretIsOn() {
    let text = "first\nsecond"
    let edit = MarkdownEditing.applying(block("Heading 2"), to: text, caret: 8)
    #expect(applied(edit, to: text) == "first\n## second")
}

@Test func applyingABlockToAnEmptyNoteWorks() {
    let edit = MarkdownEditing.applying(block("To-do"), to: "", caret: 0)
    #expect(applied(edit, to: "") == "- [ ] ")
    #expect(edit?.caret == 6)
}

@Test func oneBlockReplacesAnotherRatherThanStackingOnIt() {
    let text = "- a point"
    let edit = MarkdownEditing.applying(block("Heading 1"), to: text, caret: 4)
    #expect(applied(edit, to: text) == "# a point")
}

@Test func aTodoIsReplacedWholeAndNotJustItsBullet() {
    // "- [ ] " starts with "- ", so a shortest-first match would leave "[ ] " behind.
    let text = "- [ ] a task"
    let edit = MarkdownEditing.applying(block("Heading 1"), to: text, caret: 7)
    #expect(applied(edit, to: text) == "# a task")
}

@Test func aDeeperHeadingReplacesAShallowerOne() {
    let text = "# Title"
    #expect(applied(MarkdownEditing.applying(block("Heading 3"), to: text, caret: 3), to: text)
        == "### Title")
}

@Test func pickingTextTakesThePrefixOff() {
    let text = "### Overview"
    #expect(applied(MarkdownEditing.applying(block("Text"), to: text, caret: 6), to: text)
        == "Overview")
}

@Test func theCaretStaysNextToTheSameWord() {
    // Caret after "se" in "second". Adding "## " should leave it after "se", not at the
    // start of the line and not at the end of it.
    let text = "first\nsecond"
    let edit = MarkdownEditing.applying(block("Heading 2"), to: text, caret: 8)
    let result = applied(edit, to: text)!
    #expect(result == "first\n## second")
    #expect((result as NSString).substring(to: edit!.caret) == "first\n## se")
}

@Test func theCaretDoesNotSlideBackIntoAPrefixThatShrank() {
    // Caret inside the "- [ ] " of a to-do, which the new prefix is shorter than. It has
    // to land after the new prefix, not inside it.
    let text = "- [ ] a task"
    let edit = MarkdownEditing.applying(block("Quote"), to: text, caret: 3)
    let result = applied(edit, to: text)!
    #expect(result == "> a task")
    #expect(edit!.caret == 2)
}

@Test func aDividerGoesOnItsOwnLineUnderTheOneBeingWritten() {
    let text = "some words"
    #expect(applied(MarkdownEditing.applying(block("Divider"), to: text, caret: 4), to: text)
        == "some words\n---\n")
}

@Test func aDividerOnAnEmptyLineDoesNotAddABlankOneFirst() {
    let text = "words\n"
    #expect(applied(MarkdownEditing.applying(block("Divider"), to: text, caret: 6), to: text)
        == "words\n---\n")
}

@Test func aCaretPastTheEndIsRefusedRatherThanClamped() {
    #expect(MarkdownEditing.applying(block("Quote"), to: "abc", caret: 9) == nil)
    #expect(MarkdownEditing.applying(block("Quote"), to: "abc", caret: -1) == nil)
}

@Test func everyBlockCanBeAppliedToAPlainLine() {
    let text = "a line"
    for block in MarkdownBlock.all {
        let edit = MarkdownEditing.applying(block, to: text, caret: 3)
        #expect(edit != nil, "\(block.name) produced no edit")
        let result = applied(edit, to: text)!
        #expect(result.contains("a line"), "\(block.name) lost the words")
        #expect(edit!.caret <= (result as NSString).length, "\(block.name) put the caret past the end")
    }
}

// MARK: - Ticking a box

@Test func tickingAnEmptyBoxWritesAnX() {
    let text = "- [ ] a task"
    #expect(applied(MarkdownEditing.toggledBox(in: text, at: 8), to: text) == "- [x] a task")
}

@Test func tickingAFullBoxEmptiesIt() {
    let text = "- [x] a task"
    #expect(applied(MarkdownEditing.toggledBox(in: text, at: 8), to: text) == "- [ ] a task")
}

@Test func aCapitalXIsUntickedToo() {
    let text = "- [X] a task"
    #expect(applied(MarkdownEditing.toggledBox(in: text, at: 8), to: text) == "- [ ] a task")
}

@Test func theRightBoxIsTickedInAListOfThem() {
    let text = "- [ ] one\n- [ ] two\n- [ ] three"
    #expect(applied(MarkdownEditing.toggledBox(in: text, at: 12), to: text)
        == "- [ ] one\n- [x] two\n- [ ] three")
}

@Test func aLineWithNoBoxIsLeftAlone() {
    #expect(MarkdownEditing.toggledBox(in: "- a bullet", at: 4) == nil)
    #expect(MarkdownEditing.toggledBox(in: "# a heading", at: 4) == nil)
}

@Test func tickingDoesNotMoveTheCaret() {
    #expect(MarkdownEditing.toggledBox(in: "- [ ] a task", at: 8)?.caret == 8)
}

@Test func tickingTwiceIsWhereItStarted() {
    let text = "- [ ] a task"
    let once = applied(MarkdownEditing.toggledBox(in: text, at: 8), to: text)!
    #expect(applied(MarkdownEditing.toggledBox(in: once, at: 8), to: once) == text)
}

@Test func aTickedLineIsStillReadAsDone() {
    // The edit and the rule that reads it back have to agree, or a tapped box would tick
    // and then render as empty.
    let text = "- [ ] a task"
    let ticked = applied(MarkdownEditing.toggledBox(in: text, at: 8), to: text)!
    #expect(MarkdownSyntax.todo(of: ticked)?.isDone == true)
}
