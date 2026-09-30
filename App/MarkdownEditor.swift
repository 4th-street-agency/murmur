import AppKit
import MarkdownKit
import MurmurCore
import MurmurUI
import SwiftUI

/// A note's text, styled as you type.
///
/// The file on disk stays plain Markdown, which is the whole product: a note has to open
/// in Obsidian and survive a text editor. So this styles the text in place rather than
/// replacing it with a block model. A heading looks like a heading, and the `##` that
/// makes it one is still there, dimmed, where a person or another app can edit it.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    /// Lets the note's own keyboard shortcuts reach the text view.
    var handle: MacEditorHandle?
    var font: NSFont = .systemFont(ofSize: 14)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let textView = scroll.documentView as? NSTextView else { return scroll }

        textView.delegate = context.coordinator
        // Spelled out rather than assumed. `scrollableTextView()` returns something
        // editable today, and a text view that silently will not take a keystroke is the
        // hardest kind of broken to see: it looks exactly like an empty note.
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = font
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 0, height: 6)
        // Smart quotes turn `"` into `"` and dashes into em dashes, which corrupts
        // Markdown written to a file other tools will parse.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        MarkdownStyler.takeOverLinkPainting(of: textView)
        textView.string = text

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        // An NSScrollView has no intrinsic size worth having, so inside a SwiftUI stack
        // it can be laid out with no height at all: visible, and impossible to click into.
        scroll.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        // Over the text, because everything it draws sits on characters the styler has
        // made transparent. It follows the text view's size, which grows with the note.
        let decorations = MarkdownDecorationView(frame: textView.bounds)
        decorations.textView = textView
        decorations.autoresizingMask = [.width, .height]
        decorations.toggle = { [weak coordinator = context.coordinator] in
            coordinator?.toggleBox(at: $0)
        }
        decorations.link = { [weak coordinator = context.coordinator] index in
            guard let text = coordinator?.textView?.string else { return nil }
            return MarkdownSyntax.link(in: text, at: index)
                .flatMap { MarkdownSyntax.openable($0.url) }
        }
        decorations.follow = { NSWorkspace.shared.open($0) }
        decorations.copyLink = { url in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
        }
        decorations.removeLink = { [weak coordinator = context.coordinator] in
            coordinator?.unlink(at: $0)
        }
        textView.addSubview(decorations)

        context.coordinator.textView = textView
        context.coordinator.decorations = decorations
        handle?.emphasise = { [weak coordinator = context.coordinator] in
            coordinator?.emphasise($0)
        }
        handle?.link = { [weak coordinator = context.coordinator] in coordinator?.link() }
        handle?.unlink = { [weak coordinator = context.coordinator] in coordinator?.unlink() }
        context.coordinator.restyle()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? NSTextView else { return }
        context.coordinator.parent = self
        // Only when the model changed underneath us, or typing would fight the update and
        // the caret would jump to the end on every keystroke.
        if textView.string != text {
            let selection = textView.selectedRange()
            textView.string = text
            textView.setSelectedRange(
                NSRange(location: min(selection.location, text.utf16.count), length: 0))
            context.coordinator.restyle()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownEditor
        weak var textView: NSTextView?
        weak var decorations: MarkdownDecorationView?
        /// How long the note was before the edit being handled now.
        var lengthBeforeEdit = 0
        private lazy var menu = SlashMenu { [weak self] block in self?.insert(block) }

        init(_ parent: MarkdownEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            parent.text = textView.string
            // Only the lines that changed. Restyling the whole note on every keystroke
            // measured 11ms in a 600 line note, which is most of a frame.
            //
            // Worked out from the caret and the length rather than read from the storage:
            // `editedRange` is already `NSNotFound` by the time this runs, which sent every
            // keystroke's restyle to the end of the note instead of to the line being
            // typed on. Typing `# ` in front of a word did nothing until it was reopened.
            let after = (textView.string as NSString).length
            let edited = MarkdownEditing.edited(
                caret: textView.selectedRange().location,
                lengthBefore: lengthBeforeEdit,
                lengthAfter: after)
            lengthBeforeEdit = after
            restyle(edited: edited)
            if menu.isShowing { updateMenuQuery() } else { offerBlocksIfSlashTyped() }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            // Clicking or arrowing away from the slash ends the menu, the same as it
            // would in any editor that has one.
            guard menu.isShowing, let textView else { return }
            if textView.selectedRange().location <= menu.slashRange.location { menu.hide() }
        }

        /// Arrow keys, Return and Escape belong to the menu while it is open.
        ///
        /// Handled here rather than by giving the panel focus. The panel is
        /// non-activating on purpose: the caret has to stay in the note so typing keeps
        /// filtering, which means the text view receives the keys and passes them on.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // Return inside a list carries the marker down, and a second Return on the
            // empty item ends the list. Checked before the menu, because the menu is not
            // showing in the ordinary case and this is the ordinary case.
            if !menu.isShowing, selector == #selector(NSResponder.insertNewline(_:)),
               continueList(in: textView) {
                return true
            }
            // Tab nests a list item and Shift-Tab takes a level back. Only inside a list:
            // Tab in a paragraph is a tab, and swallowing it to indent prose would be
            // taking a key away to do something nobody asked for.
            if !menu.isShowing,
               selector == #selector(NSResponder.insertTab(_:))
                   || selector == #selector(NSResponder.insertBacktab(_:)),
               indentList(
                   in: textView,
                   outward: selector == #selector(NSResponder.insertBacktab(_:))) {
                return true
            }
            guard menu.isShowing else { return false }
            switch selector {
            case #selector(NSResponder.moveUp(_:)):
                menu.moveSelection(by: -1)
                return true
            case #selector(NSResponder.moveDown(_:)):
                menu.moveSelection(by: 1)
                return true
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
                // Only when there is something to commit, or Return in a menu showing no
                // matches would swallow the newline and appear to do nothing.
                guard menu.selected != nil else {
                    menu.hide()
                    return false
                }
                menu.commitSelection()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                menu.hide()
                return true
            default:
                return false
            }
        }

        // MARK: - Styling

        /// Re-applies attributes to the whole text.
        ///
        /// Whole-document rather than incremental: a note is a few thousand characters,
        /// styling it takes well under a frame, and an incremental version has to work out
        /// which lines a paste or an undo touched, which is where the bugs live.
        func restyle(edited: NSRange? = nil) {
            guard let storage = textView?.textStorage else { return }
            if edited == nil { lengthBeforeEdit = storage.length }
            MarkdownStyler.apply(to: storage, baseFont: parent.font, edited: edited)
            // In step with the styling, always. These two disagreeing is the one failure
            // that reads as lost text: a hidden marker with nothing drawn over it.
            decorations?.decorations = MarkdownStyler.decorations(in: storage.string)
        }

        /// Nests a list item, or takes a level back. False when Tab should do its own job.
        private func indentList(in textView: NSTextView, outward: Bool) -> Bool {
            guard let edit = ListContinuation.indent(
                in: textView.string, caret: textView.selectedRange().location, outward: outward)
            else { return false }
            textView.apply(edit)
            parent.text = textView.string
            restyle(edited: edit.range)
            return true
        }

        /// Wraps the selection in emphasis, or takes it off again.
        func emphasise(_ marker: String) {
            guard let textView else { return }
            guard let edit = MarkdownEditing.emphasising(
                marker, in: textView.string, selection: textView.selectedRange())
            else { return }
            textView.apply(edit)
            parent.text = textView.string
            restyle(edited: NSRange(
                location: edit.range.location,
                length: (edit.replacement as NSString).length))
        }

        /// Attaches an address to the selection, from the pasteboard or by asking.
        ///
        /// The pasteboard first because that is where the address nearly always is: you
        /// copied it from a browser a moment ago. Asking is the fallback rather than the
        /// ritual, so the common path is select, press, done.
        func link() {
            guard let textView else { return }
            let selection = textView.selectedRange()
            guard let address = Self.addressOnPasteboard() ?? Self.askForAddress() else { return }
            // A selection that cannot be a label, because it spans lines or holds
            // brackets, falls back to putting the address in on its own after it. That is
            // the same call with the selection collapsed, so it behaves exactly like
            // typing an address there, rather than being a second rule that could drift.
            let after = NSRange(location: NSMaxRange(selection), length: 0)
            guard let edit = MarkdownEditing.linking(address, in: textView.string, selection: selection)
                ?? MarkdownEditing.linking(address, in: textView.string, selection: after)
            else { return }
            textView.apply(edit)
            parent.text = textView.string
            restyle(edited: NSRange(
                location: edit.range.location, length: (edit.replacement as NSString).length))
        }

        /// Takes the link off some words and leaves the words.
        ///
        /// A character offset when it came from a link's own menu, and the selection when
        /// it came from the keyboard. Nothing happens when neither is in a labelled link,
        /// which includes a bare address: there is nothing hidden there to take off.
        func unlink(at location: Int? = nil) {
            guard let textView else { return }
            let selection = location.map { NSRange(location: $0, length: 0) }
                ?? textView.selectedRange()
            guard let edit = MarkdownEditing.unlinking(in: textView.string, selection: selection)
            else { return }
            textView.apply(edit)
            parent.text = textView.string
            restyle(edited: NSRange(
                location: edit.range.location, length: (edit.replacement as NSString).length))
        }

        /// An address sitting on the pasteboard, if what is there is one.
        private static func addressOnPasteboard() -> String? {
            guard let text = NSPasteboard.general.string(forType: .string)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                MarkdownSyntax.openable(text) != nil
            else { return nil }
            return text
        }

        /// Asks for an address, for when the pasteboard is not holding one.
        private static func askForAddress() -> String? {
            let alert = NSAlert()
            alert.messageText = "Link to"
            alert.informativeText = "Paste or type a web address."
            alert.addButton(withTitle: "Link")
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            field.placeholderString = "https://"
            alert.accessoryView = field
            // So typing goes into the field rather than into the note behind the sheet.
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            let typed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            return typed.isEmpty ? nil : typed
        }

        /// Pasting an address over words makes those words the link.
        ///
        /// Caught here rather than by subclassing the text view: a paste arrives as a
        /// replacement like any other, and this is the one place every replacement passes
        /// through. Typing cannot be mistaken for it, because a typed character is never a
        /// whole web address.
        func textView(
            _ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?
        ) -> Bool {
            guard let pasted = replacementString?.trimmingCharacters(in: .whitespacesAndNewlines),
                  range.length > 0,
                  MarkdownSyntax.openable(pasted) != nil,
                  let edit = MarkdownEditing.linking(pasted, in: textView.string, selection: range)
            else { return true }
            textView.apply(edit)
            parent.text = textView.string
            restyle(edited: NSRange(
                location: edit.range.location, length: (edit.replacement as NSString).length))
            return false
        }

        /// Carries a list down a line, or ends it. False when Return should do its job.
        private func continueList(in textView: NSTextView) -> Bool {
            guard let edit = ListContinuation.returnPressed(
                in: textView.string, caret: textView.selectedRange().location)
            else { return false }
            textView.apply(edit)
            parent.text = textView.string
            restyle(edited: NSRange(
                location: edit.range.location,
                length: (edit.replacement as NSString).length))
            return true
        }

        /// Ticks or unticks the box that was clicked.
        ///
        /// Through the text storage rather than by rewriting the whole string, so undo
        /// still has one character to put back and the caret does not move.
        func toggleBox(at location: Int) {
            guard let textView else { return }
            guard let edit = MarkdownEditing.toggledBox(in: textView.string, at: location) else {
                Log.failure("todo.toggle.missed", ["location": "\(location)"])
                return
            }
            textView.apply(edit, keepingSelection: true)
            parent.text = textView.string
            restyle(edited: edit.range)
        }

        // MARK: - The slash menu

        /// Offers block types when `/` is typed where one could start.
        ///
        /// Only at the beginning of a line or after a space, so a URL or a date does not
        /// open a menu mid-word.
        private func offerBlocksIfSlashTyped() {
            guard let textView else { return }
            let caret = textView.selectedRange().location
            guard MarkdownSyntax.opensBlockMenu(in: textView.string, caret: caret) else {
                Log.event("slash.declined", ["caret": "\(caret)"])
                return
            }
            let slash = NSRange(location: caret - 1, length: 1)
            let anchor = screenPoint(of: slash)
            Log.event("slash.open", ["caret": "\(caret)", "x": "\(Int(anchor.x))", "y": "\(Int(anchor.y))"])
            menu.show(at: anchor, replacing: slash)
        }

        /// What has been typed since the slash, which is the query.
        ///
        /// A space ends it. Someone who typed "/ " wanted a slash and a space, not a menu,
        /// and leaving it open would eat their next Return.
        private func updateMenuQuery() {
            guard let textView else { return }
            let text = textView.string as NSString
            let start = menu.slashRange.location + 1
            let caret = textView.selectedRange().location
            guard caret >= start, caret <= text.length else { menu.hide(); return }

            let query = text.substring(with: NSRange(location: start, length: caret - start))
            guard !query.contains(" "), !query.contains("\n") else { menu.hide(); return }
            menu.update(query: query)
        }

        /// The bottom-left of a character, in screen coordinates.
        ///
        /// Measured on the slash rather than on the caret. A caret is a zero-length
        /// selection, which has no glyph to bound, so the rectangle came back empty and
        /// the panel was positioned at the origin: off screen, and so invisible about
        /// two times in three. The slash is a real character and always has a box.
        private func screenPoint(of range: NSRange) -> NSPoint {
            guard let textView,
                  let layout = textView.layoutManager,
                  let container = textView.textContainer,
                  let window = textView.window
            else { return .zero }
            let glyph = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var rect = layout.boundingRect(forGlyphRange: glyph, in: container)
            rect.origin.x += textView.textContainerOrigin.x
            rect.origin.y += textView.textContainerOrigin.y

            // A last resort rather than a silent zero: better in the wrong corner of the
            // right window than in the corner of the screen.
            if rect.isEmpty { rect = NSRect(origin: textView.textContainerOrigin, size: .zero) }

            let inWindow = textView.convert(rect, to: nil)
            return window.convertPoint(toScreen: NSPoint(x: inWindow.minX, y: inWindow.minY))
        }

        /// Replaces the slash and everything typed after it with the block's Markdown.
        private func insert(_ block: MarkdownBlock) {
            guard let textView else { return }
            menu.hide()
            guard let edit = MarkdownEditing.replacement(
                for: block,
                slashAt: menu.slashRange.location,
                caret: textView.selectedRange().location,
                length: (textView.string as NSString).length
            ) else {
                Log.failure("slash.insert.refused", ["block": block.name])
                return
            }
            // Through the view, not the storage. A heading picked from the menu has to be
            // something Command Z can take back on its own.
            textView.apply(edit)
            parent.text = textView.string
            restyle(edited: edit.range)
        }
    }
}


/// Lets the note screen reach the editor's coordinator.
///
/// A box rather than a binding, because the action belongs to an AppKit object the SwiftUI
/// view does not own and must not copy. The same shape the phone's editor uses.
@MainActor
final class MacEditorHandle {
    var emphasise: ((String) -> Void)?
    var link: (() -> Void)?
    var unlink: (() -> Void)?
}
