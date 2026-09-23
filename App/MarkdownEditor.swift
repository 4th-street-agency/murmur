import AppKit
import SwiftUI

/// A note's text, styled as you type.
///
/// The file on disk stays plain Markdown, which is the whole product: a note has to open
/// in Obsidian and survive a text editor. So this styles the text in place rather than
/// replacing it with a block model. A heading looks like a heading, and the `##` that
/// makes it one is still there, dimmed, where a person or another app can edit it.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    var font: NSFont = .systemFont(ofSize: 14)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let textView = scroll.documentView as? NSTextView else { return scroll }

        textView.delegate = context.coordinator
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
        textView.string = text

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true

        context.coordinator.textView = textView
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

        init(_ parent: MarkdownEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            parent.text = textView.string
            restyle()
            offerBlocksIfSlashTyped()
        }

        // MARK: - Styling

        /// Re-applies attributes to the whole text.
        ///
        /// Whole-document rather than incremental: a note is a few thousand characters,
        /// styling it takes well under a frame, and an incremental version has to work out
        /// which lines a paste or an undo touched, which is where the bugs live.
        func restyle() {
            guard let textView, let storage = textView.textStorage else { return }
            let text = storage.string
            let full = NSRange(location: 0, length: (text as NSString).length)

            storage.beginEditing()
            storage.setAttributes(
                [.font: parent.font, .foregroundColor: NSColor.labelColor], range: full)

            (text as NSString).enumerateSubstrings(in: full, options: .byLines) {
                line, lineRange, _, _ in
                guard let line else { return }
                self.style(line: line, at: lineRange, in: storage)
            }
            storage.endEditing()
        }

        private func style(line: String, at range: NSRange, in storage: NSTextStorage) {
            let heading: [(marker: String, size: CGFloat, weight: NSFont.Weight)] = [
                ("### ", 16, .semibold), ("## ", 20, .semibold), ("# ", 26, .bold),
            ]
            for level in heading where line.hasPrefix(level.marker) {
                let markerLength = (level.marker as NSString).length
                storage.addAttributes(
                    [.font: NSFont.systemFont(ofSize: level.size, weight: level.weight)],
                    range: range)
                // The marker stays in the text but steps out of the way, so the line
                // reads as a heading while remaining editable Markdown.
                storage.addAttributes(
                    [.foregroundColor: NSColor.tertiaryLabelColor,
                     .font: NSFont.systemFont(ofSize: level.size * 0.7, weight: .regular)],
                    range: NSRange(location: range.location, length: markerLength))
                return
            }

            if line.hasPrefix("> ") {
                storage.addAttributes([.foregroundColor: NSColor.secondaryLabelColor], range: range)
                return
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                storage.addAttributes(
                    [.foregroundColor: NSColor.tertiaryLabelColor],
                    range: NSRange(location: range.location, length: 2))
            }
            inline(in: line, at: range, storage: storage)
        }

        /// Bold, italic and code, without a Markdown parser.
        ///
        /// Paired markers on one line only. A full parser would also have to decide what
        /// half-typed emphasis means, and the answer while someone is typing is "nothing
        /// yet", which is exactly what not matching gives.
        private func inline(in line: String, at range: NSRange, storage: NSTextStorage) {
            let patterns: [(String, (NSRange) -> [NSAttributedString.Key: Any])] = [
                ("\\*\\*(.+?)\\*\\*", { _ in [.font: NSFont.boldSystemFont(ofSize: 14)] }),
                ("`(.+?)`", { _ in
                    [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                     .foregroundColor: NSColor.systemPink]
                }),
            ]
            for (pattern, attributes) in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
                let lineRange = NSRange(location: 0, length: (line as NSString).length)
                for match in regex.matches(in: line, range: lineRange) {
                    let absolute = NSRange(
                        location: range.location + match.range.location, length: match.range.length)
                    storage.addAttributes(attributes(absolute), range: absolute)
                }
            }
        }

        // MARK: - The slash menu

        /// Offers block types when `/` is typed where one could start.
        ///
        /// Only at the beginning of a line or after a space, so a URL or a date does not
        /// open a menu mid-word.
        private func offerBlocksIfSlashTyped() {
            guard let textView else { return }
            let text = textView.string as NSString
            let caret = textView.selectedRange().location
            guard caret > 0, caret <= text.length else { return }
            guard text.substring(with: NSRange(location: caret - 1, length: 1)) == "/" else { return }
            if caret > 1 {
                let before = text.substring(with: NSRange(location: caret - 2, length: 1))
                guard before == "\n" || before == " " else { return }
            }
            showBlockMenu(replacing: NSRange(location: caret - 1, length: 1))
        }

        private func showBlockMenu(replacing slash: NSRange) {
            guard let textView else { return }
            let menu = NSMenu()
            menu.autoenablesItems = false
            for block in MarkdownBlock.all {
                let item = NSMenuItem(
                    title: block.name, action: #selector(pickBlock(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = Picked(block: block, slash: slash)
                item.image = NSImage(
                    systemSymbolName: block.symbol, accessibilityDescription: nil)
                menu.addItem(item)
            }

            // Anchored at the caret, so the menu appears where the text is being written.
            var point = NSPoint(x: 0, y: 0)
            if let layout = textView.layoutManager, let container = textView.textContainer {
                let glyph = layout.glyphRange(
                    forCharacterRange: slash, actualCharacterRange: nil)
                var rect = layout.boundingRect(forGlyphRange: glyph, in: container)
                rect.origin.x += textView.textContainerOrigin.x
                rect.origin.y += textView.textContainerOrigin.y
                point = NSPoint(x: rect.minX, y: rect.maxY + 4)
            }
            menu.popUp(positioning: nil, at: point, in: textView)
        }

        @objc private func pickBlock(_ sender: NSMenuItem) {
            guard let picked = sender.representedObject as? Picked,
                  let textView, let storage = textView.textStorage
            else { return }

            // Replaces the "/" itself, so choosing a block never leaves the trigger behind.
            let replacement = picked.block.prefix
            storage.replaceCharacters(in: picked.slash, with: replacement)
            textView.setSelectedRange(
                NSRange(location: picked.slash.location + (replacement as NSString).length, length: 0))
            parent.text = textView.string
            restyle()
        }

        private final class Picked: NSObject {
            let block: MarkdownBlock
            let slash: NSRange
            init(block: MarkdownBlock, slash: NSRange) {
                self.block = block
                self.slash = slash
            }
        }
    }
}

/// What the slash menu offers. Each one is the Markdown a line starts with.
struct MarkdownBlock: Sendable {
    let name: String
    let prefix: String
    let symbol: String

    static let all: [MarkdownBlock] = [
        MarkdownBlock(name: "Text", prefix: "", symbol: "textformat"),
        MarkdownBlock(name: "Heading 1", prefix: "# ", symbol: "textformat.size.larger"),
        MarkdownBlock(name: "Heading 2", prefix: "## ", symbol: "textformat.size"),
        MarkdownBlock(name: "Heading 3", prefix: "### ", symbol: "textformat.size.smaller"),
        MarkdownBlock(name: "Bulleted list", prefix: "- ", symbol: "list.bullet"),
        MarkdownBlock(name: "Numbered list", prefix: "1. ", symbol: "list.number"),
        MarkdownBlock(name: "To-do", prefix: "- [ ] ", symbol: "checklist"),
        MarkdownBlock(name: "Quote", prefix: "> ", symbol: "text.quote"),
        MarkdownBlock(name: "Divider", prefix: "---\n", symbol: "minus"),
        MarkdownBlock(name: "Code", prefix: "```\n", symbol: "chevron.left.forwardslash.chevron.right"),
    ]
}
