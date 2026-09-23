#if canImport(AppKit)
import AppKit
import Foundation
import Testing
@testable import MarkdownKit

/// Hands the text view an undo manager.
///
/// A responder finds one by walking up to its window, and these views have no window, so
/// without this `undoManager` is nil and every undo test passes for the wrong reason. In
/// the app the window provides it.
private final class UndoProvider: NSObject, NSTextViewDelegate {
    let manager: UndoManager
    override init() {
        manager = UndoManager()
        super.init()
    }
    func undoManager(for view: NSTextView) -> UndoManager? { manager }
}

/// Kept alive for the length of a test, since a text view holds its delegate weakly.
@MainActor private var providers: [UndoProvider] = []

@MainActor
private func editor(_ text: String, caret: Int) -> NSTextView {
    let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
    let provider = UndoProvider()
    providers.append(provider)
    view.delegate = provider
    view.isEditable = true
    view.isRichText = false
    view.allowsUndo = true
    view.string = text
    view.setSelectedRange(NSRange(location: caret, length: 0))
    // Only now, and only after the text above is in. The run loop closes an undo group per
    // event; there is no run loop here, so the grouping is done by hand and every edit
    // below has to sit inside `asOneEvent`. Without this, one undo takes back the whole
    // test and the ordering these tests are about cannot be seen at all.
    provider.manager.removeAllActions()
    provider.manager.groupsByEvent = false
    return view
}

/// One user event: what the run loop wraps around each edit in the running app.
@MainActor
private func asOneEvent<T>(_ view: NSTextView, _ body: () -> T) -> T {
    view.undoManager?.beginUndoGrouping()
    defer { view.undoManager?.endUndoGrouping() }
    return body()
}

private func block(_ name: String) -> MarkdownBlock {
    MarkdownBlock.all.first { $0.name == name }!
}

@MainActor
private func applyBlock(_ name: String, to view: NSTextView) -> Bool {
    asOneEvent(view) {
        guard let edit = MarkdownEditing.applying(
            block(name), to: view.string, caret: view.selectedRange().location) else { return false }
        return view.apply(edit)
    }
}

@MainActor
@Test func applyingABlockPutsThePrefixIn() {
    let view = editor("some words", caret: 5)
    #expect(applyBlock("Heading 2", to: view))
    #expect(view.string == "## some words")
}

@MainActor
@Test func applyingABlockCanBeUndone() {
    // The reason this goes through the text view at all. Writing to the storage changed
    // the text and told undo nothing, so Command Z took back the wrong thing.
    let view = editor("some words", caret: 5)
    _ = applyBlock("Heading 2", to: view)

    #expect(view.undoManager?.canUndo == true, "the change was invisible to undo")
    view.undoManager?.undo()
    #expect(view.string == "some words")
}

@MainActor
@Test func tickingABoxCanBeUndone() {
    let view = editor("- [ ] a task", caret: 8)
    asOneEvent(view) {
        let edit = MarkdownEditing.toggledBox(in: view.string, at: 8)!
        view.apply(edit, keepingSelection: true)
    }
    #expect(view.string == "- [x] a task")
    #expect(view.undoManager?.canUndo == true)
    view.undoManager?.undo()
    #expect(view.string == "- [ ] a task")
}

@MainActor
@Test func undoTakesBackTheBlockBeforeTheTypingThatCameFirst() {
    // The failure the old way produced: type, then pick a block, then undo, and the block
    // stayed while the typing went. They have to come back in the order they happened.
    let view = editor("", caret: 0)
    asOneEvent(view) {
        _ = view.shouldChangeText(in: NSRange(location: 0, length: 0), replacementString: "hello")
        view.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 0), with: "hello")
        view.didChangeText()
        view.setSelectedRange(NSRange(location: 5, length: 0))
    }
    _ = applyBlock("Quote", to: view)
    #expect(view.string == "> hello")

    view.undoManager?.undo()
    #expect(view.string == "hello", "undo left \(view.string.debugDescription)")
    view.undoManager?.undo()
    #expect(view.string == "", "the typing should come back off next")
}

@MainActor
@Test func twoBlocksUndoOneAtATime() {
    let view = editor("words", caret: 3)
    _ = applyBlock("Heading 1", to: view)
    _ = applyBlock("Quote", to: view)
    #expect(view.string == "> words")

    view.undoManager?.undo()
    #expect(view.string == "# words")
    view.undoManager?.undo()
    #expect(view.string == "words")
}

@MainActor
@Test func aTickLeavesTheCaretWhereTheWriterLeftIt() {
    let view = editor("- [ ] a task\nsecond line", caret: 20)
    asOneEvent(view) {
        let edit = MarkdownEditing.toggledBox(in: view.string, at: 2)!
        view.apply(edit, keepingSelection: true)
    }
    #expect(view.selectedRange().location == 20)
}

@MainActor
@Test func applyingABlockMovesTheCaretWithTheWords() {
    let view = editor("some words", caret: 5)
    _ = applyBlock("Heading 2", to: view)
    #expect(view.selectedRange().location == 8)
}

@MainActor
@Test func aViewThatCannotBeEditedRefusesRatherThanWritingAnyway() {
    let view = editor("some words", caret: 5)
    view.isEditable = false
    #expect(applyBlock("Quote", to: view) == false)
    #expect(view.string == "some words")
}
#endif
