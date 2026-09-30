import MarkdownKit
import SwiftUI
import UIKit

/// The note's text, styled as it is typed, with a formatting bar above the keyboard.
///
/// The same rules as the Mac's editor, from `MarkdownKit`: the file stays plain Markdown
/// and the styling is applied in place, so a heading looks like one and the `##` that
/// makes it one is still there for Obsidian to read.
///
/// The Mac opens its block menu with a slash. The phone does not, and should not: typing
/// `/` on an iPhone means leaving the letters for the number keyboard, which is a worse
/// gesture than the row of buttons the keyboard already has room for. So the blocks are
/// always on screen while the keyboard is, the way Notes does it.
struct MarkdownEditor: UIViewRepresentable {
    @Binding var text: String
    /// True while the keyboard is up for this editor, so the screen knows to show the bar.
    @Binding var isEditing: Bool
    /// What the caret's line is right now, so the bar can show which one it is.
    @Binding var block: MarkdownBlock
    /// True when the caret is inside a labelled link, so the bar offers to take it off
    /// rather than to add another. Reported the same way the block is, because it changes
    /// for the same reason: the caret moved.
    @Binding var inLink: Bool
    /// Handed the coordinator's actions, so the bar can drive it.
    var handle: EditorHandle?
    var font: UIFont = .systemFont(ofSize: 17)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = DecoratedTextView(frame: .zero, textContainer: nil)
        view.delegate = context.coordinator
        view.font = font
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 6, left: 0, bottom: 120, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.alwaysBounceVertical = true
        // Smart quotes and dashes rewrite what gets written to the file, and the file is
        // Markdown another tool will parse.
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.autocorrectionType = .default
        MarkdownStyler.takeOverLinkPainting(of: view)
        view.text = text
        view.decorationView.toggle = { [weak coordinator = context.coordinator] in
            coordinator?.toggleBox(at: $0)
        }
        view.decorationView.link = { [weak coordinator = context.coordinator] index in
            guard let text = coordinator?.textView?.text else { return nil }
            return MarkdownSyntax.link(in: text, at: index)
                .flatMap { MarkdownSyntax.openable($0.url) }
        }
        view.decorationView.follow = { UIApplication.shared.open($0) }
        context.coordinator.textView = view
        handle?.apply = { [weak coordinator = context.coordinator] in coordinator?.apply($0) }
        handle?.emphasise = { [weak coordinator = context.coordinator] in
            coordinator?.emphasise($0)
        }
        handle?.link = { [weak coordinator = context.coordinator] in coordinator?.link($0) }
        handle?.unlink = { [weak coordinator = context.coordinator] in coordinator?.unlink() }
        context.coordinator.restyle()
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        // Only when the model changed underneath, or the caret would jump to the end on
        // every keystroke as SwiftUI pushed the text back down.
        if view.text != text {
            let selection = view.selectedRange
            // Flagged, because assigning the text fires the selection delegate, and
            // writing SwiftUI state from inside a SwiftUI update is the warning that
            // turns into a missed redraw.
            context.coordinator.isPushingText = true
            view.text = text
            view.selectedRange = NSRange(
                location: min(selection.location, (text as NSString).length), length: 0)
            context.coordinator.isPushingText = false
            context.coordinator.restyle()
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MarkdownEditor
        weak var textView: DecoratedTextView?
        /// True while `updateUIView` is assigning the text, so the delegate callbacks it
        /// sets off do not write back into the state that caused them.
        var isPushingText = false
        /// How long the note was before the edit being handled now.
        var lengthBeforeEdit = 0

        init(_ parent: MarkdownEditor) { self.parent = parent }

        func textViewDidBeginEditing(_ view: UITextView) {
            parent.isEditing = true
            reportBlock()
        }

        func textViewDidEndEditing(_ view: UITextView) {
            parent.isEditing = false
        }

        /// Return inside a list carries the marker down, and a second Return on the empty
        /// item ends the list.
        func textView(
            _ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String
        ) -> Bool {
            // Pasting an address over words makes those words the link. Before the Return
            // rule below, because a paste is neither a Return nor a caret sitting still.
            if range.length > 0,
               case let pasted = text.trimmingCharacters(in: .whitespacesAndNewlines),
               MarkdownSyntax.openable(pasted) != nil,
               let edit = MarkdownEditing.linking(pasted, in: view.text, selection: range),
               let decorated = textView {
                decorated.apply(edit)
                decorated.selectedRange = NSRange(location: edit.caret, length: 0)
                parent.text = decorated.text
                lengthBeforeEdit = (decorated.text as NSString).length
                restyle(edited: NSRange(
                    location: edit.range.location, length: (edit.replacement as NSString).length))
                reportBlock()
                return false
            }
            guard text == "\n", range.length == 0 else { return true }
            guard let edit = ListContinuation.returnPressed(
                in: view.text, caret: range.location) else { return true }
            guard let decorated = textView else { return true }
            decorated.apply(edit)
            parent.text = decorated.text
            lengthBeforeEdit = (decorated.text as NSString).length
            restyle(edited: NSRange(
                location: edit.range.location,
                length: (edit.replacement as NSString).length))
            reportBlock()
            return false
        }

        /// Attaches an address to the selection. The Mac's copy carries the reasoning.
        func link(_ address: String) {
            guard let view = textView else { return }
            let selection = view.selectedRange
            let after = NSRange(location: NSMaxRange(selection), length: 0)
            guard let edit = MarkdownEditing.linking(address, in: view.text, selection: selection)
                ?? MarkdownEditing.linking(address, in: view.text, selection: after)
            else { return }
            view.apply(edit)
            view.selectedRange = NSRange(location: edit.caret, length: 0)
            parent.text = view.text
            lengthBeforeEdit = (view.text as NSString).length
            restyle(edited: NSRange(
                location: edit.range.location, length: (edit.replacement as NSString).length))
            reportBlock()
        }

        /// Takes the link off the words the caret is in, and leaves the words.
        func unlink() {
            guard let view = textView,
                  let edit = MarkdownEditing.unlinking(in: view.text, selection: view.selectedRange)
            else { return }
            view.apply(edit)
            view.selectedRange = NSRange(location: edit.caret, length: 0)
            parent.text = view.text
            lengthBeforeEdit = (view.text as NSString).length
            restyle(edited: NSRange(
                location: edit.range.location, length: (edit.replacement as NSString).length))
            reportBlock()
        }

        func textViewDidChange(_ view: UITextView) {
            parent.text = view.text
            // Only the lines that changed, worked out from the caret and the length. See
            // the Mac's editor: `editedRange` is `NSNotFound` by now, which restyled the
            // end of the note instead of the line being typed on.
            let after = (view.text as NSString).length
            let edited = MarkdownEditing.edited(
                caret: view.selectedRange.location,
                lengthBefore: lengthBeforeEdit,
                lengthAfter: after)
            lengthBeforeEdit = after
            restyle(edited: edited)
            reportBlock()
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            reportBlock()
        }

        func restyle(edited: NSRange? = nil) {
            guard let view = textView else { return }
            if edited == nil { lengthBeforeEdit = (view.text as NSString).length }
            MarkdownStyler.apply(to: view.textStorage, baseFont: parent.font, edited: edited)
            // In step with the styling, always. These two disagreeing is the one failure
            // that reads as lost text: a hidden marker with nothing drawn over it.
            view.decorationView.decorations = MarkdownStyler.decorations(in: view.text)
            view.setNeedsLayout()
        }

        /// Tells the bar what the caret is sitting in.
        private func reportBlock() {
            guard !isPushingText, let view = textView else { return }
            let text = view.text as NSString
            let caret = min(view.selectedRange.location, text.length)
            let line = text.substring(with: text.lineRange(for: NSRange(location: caret, length: 0)))
            let found = MarkdownBlock.current(of: line.hasSuffix("\n") ? String(line.dropLast()) : line)
            if found != parent.block { parent.block = found }
            // Only a labelled link, because a bare address has nothing hidden to take off.
            let linked = MarkdownSyntax.link(in: view.text, at: caret).map { !$0.hidden.isEmpty }
            if linked ?? false != parent.inLink { parent.inLink = linked ?? false }
        }

        /// Makes the caret's line into the block that was tapped.
        func apply(_ block: MarkdownBlock) {
            guard let view = textView else { return }
            guard let edit = MarkdownEditing.applying(
                block, to: view.text, caret: view.selectedRange.location) else { return }
            // Through the view, not the storage, so undo has the change.
            view.apply(edit)
            parent.text = view.text
            restyle(edited: edit.range)
            reportBlock()
        }

        /// Wraps the selection in emphasis, or takes it off again.
        ///
        /// The selection survives, so a second tap is a second tap on the same words
        /// rather than on whatever the caret landed next to.
        func emphasise(_ marker: String) {
            guard let view = textView else { return }
            let selection = view.selectedRange
            guard let edit = MarkdownEditing.emphasising(
                marker, in: view.text, selection: selection) else { return }
            view.apply(edit)
            let marks = (marker as NSString).length
            view.selectedRange = selection.length > 0
                ? NSRange(location: edit.range.location + marks, length: selection.length)
                : NSRange(location: edit.caret, length: 0)
            parent.text = view.text
            lengthBeforeEdit = (view.text as NSString).length
            restyle(edited: NSRange(
                location: edit.range.location,
                length: (edit.replacement as NSString).length))
        }

        /// Ticks or unticks the box that was tapped.
        ///
        /// Through the text storage rather than by rewriting the whole string, so undo
        /// still has one character to put back and the caret does not move.
        func toggleBox(at location: Int) {
            guard let view = textView else { return }
            guard let edit = MarkdownEditing.toggledBox(in: view.text, at: location) else { return }
            view.apply(edit, keepingSelection: true)
            parent.text = view.text
            restyle(edited: edit.range)
        }
    }
}

/// Lets the screen reach the editor's coordinator.
///
/// A box rather than a binding, because the action belongs to a UIKit object the SwiftUI
/// view does not own and must not copy.
@MainActor
final class EditorHandle {
    var apply: ((MarkdownBlock) -> Void)?
    var emphasise: ((String) -> Void)?
    var link: ((String) -> Void)?
    var unlink: (() -> Void)?
}

/// The block types, in a row above the keyboard.
///
/// Every option, always, scrolling sideways. There is no trigger to discover and nothing
/// to type first: the one the caret is already in is the one lit up, and tapping another
/// changes the line to it.
struct BlockBar: View {
    let current: MarkdownBlock
    /// True when the caret is in a link, which is when the chip offers to remove it.
    /// Before the closures, so the call site can still pass them trailing.
    let inLink: Bool
    let pick: (MarkdownBlock) -> Void
    let emphasise: (String) -> Void
    let link: (String) -> Void
    let unlink: () -> Void
    @State private var asking = false
    @State private var typed = ""

    /// The address on the pasteboard, or else ask for one.
    ///
    /// Copying a link and coming here to use it is the whole of what this button is for,
    /// so the common path is one tap. `hasURLs` is checked first because reading the
    /// pasteboard is what shows the "pasted from" banner, and a tap that finds nothing
    /// should not have cost the reader a notice about it.
    private func askForLink() {
        if UIPasteboard.general.hasURLs,
           let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           MarkdownSyntax.openable(text) != nil {
            link(text)
            return
        }
        typed = ""
        asking = true
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    // First, and never scrolled past. Bold and italic are reached far more
                    // often than a code fence, and they act on what is selected rather
                    // than on the line, so they sit apart from the blocks.
                    emphasisChip("Bold", "bold", "**")
                    emphasisChip("Italic", "italic", "*")
                    // One chip rather than two. Adding a link and taking one off are
                    // never both available: the caret is either in a link or it is not.
                    Button { inLink ? unlink() : askForLink() } label: {
                        plainChip(inLink ? "Unlink" : "Link", inLink ? "minus.circle" : "link")
                    }
                    .buttonStyle(.plain)
                    Divider().frame(height: 22).padding(.horizontal, 2)

                    ForEach(MarkdownBlock.all) { block in
                        Button { pick(block) } label: { chip(block) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        .background(.bar)
        .alert("Link to", isPresented: $asking) {
            TextField("https://", text: $typed)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("Cancel", role: .cancel) {}
            Button("Link") {
                let address = typed.trimmingCharacters(in: .whitespacesAndNewlines)
                if !address.isEmpty { link(address) }
            }
        } message: {
            Text("Paste or type a web address.")
        }
    }

    /// A chip that acts on the selection rather than naming the caret's block, so it is
    /// never the lit one.
    private func plainChip(_ name: String, _ symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 12))
            Text(name).font(.subheadline)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .foregroundStyle(Color.primary)
        .background(Capsule().fill(Color(.secondarySystemBackground)))
    }

    private func emphasisChip(_ name: String, _ symbol: String, _ marker: String) -> some View {
        Button { emphasise(marker) } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 12))
                Text(name).font(.subheadline)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .foregroundStyle(Color.primary)
            .background(Capsule().fill(Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
    }

    private func chip(_ block: MarkdownBlock) -> some View {
        let isCurrent = block == current
        return HStack(spacing: 5) {
            Image(systemName: block.symbol).font(.system(size: 12))
            Text(block.short).font(.subheadline.weight(isCurrent ? .semibold : .regular))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
        .background(
            Capsule().fill(
                isCurrent
                    ? Color.accentColor.opacity(0.15)
                    : Color(.secondarySystemBackground)))
    }
}
