#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Foundation

// Applying an edit to a live text view.
//
// Not `textStorage.replaceCharacters`, which is what this used to be. Writing to the
// storage changes the text and tells the undo manager nothing, so Command Z after picking
// a heading from the menu took back the letter typed before it and left the heading
// behind. In a note being written during a call, an edit that cannot be taken back is the
// worst kind: the one you notice afterwards.

#if canImport(AppKit)

public extension NSTextView {
    /// Applies an edit through the text view, so undo has it.
    ///
    /// Returns false when the view refuses the change, which is the answer when the text
    /// is not editable. The caller has nothing to fix in that case, so it is not an error.
    @discardableResult
    func apply(_ edit: MarkdownEdit, keepingSelection: Bool = false) -> Bool {
        let selection = selectedRange()
        // Its own step in the undo stack. Without this the text view folds the change in
        // with the typing that came before it, and one Command Z takes back the sentence
        // as well as the heading that was just put on it.
        breakUndoCoalescing()
        guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else {
            return false
        }
        textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
        didChangeText()
        // A tick keeps the caret where the writer left it: pressing a box is not a typing
        // gesture and should not move the insertion point into the line that was pressed.
        setSelectedRange(
            keepingSelection
                ? NSRange(location: min(selection.location, (string as NSString).length), length: 0)
                : NSRange(location: edit.caret, length: 0))
        return true
    }
}

#else

public extension UITextView {
    /// Applies an edit through the text view, so undo has it.
    ///
    /// `replace(_:withText:)` rather than a write to the storage, because it goes through
    /// the text input system, which is what registers the undo step and tells the delegate.
    @discardableResult
    func apply(_ edit: MarkdownEdit, keepingSelection: Bool = false) -> Bool {
        let selection = selectedRange
        guard let start = position(from: beginningOfDocument, offset: edit.range.location),
              let end = position(from: start, offset: edit.range.length),
              let range = textRange(from: start, to: end)
        else { return false }
        replace(range, withText: edit.replacement)
        selectedRange = keepingSelection
            ? NSRange(location: min(selection.location, (text as NSString).length), length: 0)
            : NSRange(location: edit.caret, length: 0)
        return true
    }
}

#endif
