import MarkdownKit
import SwiftUI
import UIKit

/// The note's text, styled as it is typed, with a slash menu for block types.
///
/// The same idea as the Mac's editor and the same rules, from `MarkdownKit`: the file
/// stays plain Markdown and the styling is applied in place, so a heading looks like one
/// and the `##` that makes it one is still there for Obsidian to read.
struct MarkdownEditor: UIViewRepresentable {
    @Binding var text: String
    /// What has been typed after a slash, or nil when no menu is open.
    @Binding var slashQuery: String?
    /// Handed the coordinator's actions, so the menu above the keyboard can drive it.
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
        view.text = text
        context.coordinator.textView = view
        handle?.insert = { [weak coordinator = context.coordinator] in coordinator?.insert($0) }
        handle?.close = { [weak coordinator = context.coordinator] in coordinator?.close() }
        context.coordinator.restyle()
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        // Only when the model changed underneath, or the caret would jump to the end on
        // every keystroke as SwiftUI pushed the text back down.
        if view.text != text {
            let selection = view.selectedRange
            view.text = text
            view.selectedRange = NSRange(
                location: min(selection.location, (text as NSString).length), length: 0)
            context.coordinator.restyle()
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MarkdownEditor
        weak var textView: DecoratedTextView?
        /// Where the slash sits while its menu is open.
        private(set) var slashLocation: Int?

        init(_ parent: MarkdownEditor) { self.parent = parent }

        func textViewDidChange(_ view: UITextView) {
            parent.text = view.text
            restyle()
            if slashLocation != nil { updateQuery() } else { offerBlocksIfSlashTyped() }
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard let slash = slashLocation else { return }
            if view.selectedRange.location <= slash { close() }
        }

        func restyle() {
            guard let view = textView else { return }
            MarkdownStyler.apply(to: view.textStorage, baseFont: parent.font)
            // In step with the styling, always. These two disagreeing is the one failure
            // that reads as lost text: a hidden marker with nothing drawn over it.
            view.decorationView.decorations = MarkdownStyler.decorations(in: view.text)
            view.setNeedsLayout()
        }

        private func offerBlocksIfSlashTyped() {
            guard let view = textView else { return }
            let caret = view.selectedRange.location
            guard MarkdownSyntax.opensBlockMenu(in: view.text, caret: caret) else { return }
            slashLocation = caret - 1
            parent.slashQuery = ""
        }

        /// What has been typed since the slash. A space ends it, the same as on the Mac.
        private func updateQuery() {
            guard let view = textView, let slash = slashLocation else { return }
            let text = view.text as NSString
            let start = slash + 1
            let caret = view.selectedRange.location
            guard caret >= start, caret <= text.length else { close(); return }
            let query = text.substring(with: NSRange(location: start, length: caret - start))
            guard !query.contains(" "), !query.contains("\n") else { close(); return }
            parent.slashQuery = query
        }

        func close() {
            slashLocation = nil
            parent.slashQuery = nil
        }

        /// Replaces the slash and the query with the block's Markdown.
        func insert(_ block: MarkdownBlock) {
            guard let view = textView, let slash = slashLocation else { return }
            let caret = view.selectedRange.location
            close()
            guard let edit = MarkdownEditing.replacement(
                for: block, slashAt: slash, caret: caret, length: (view.text as NSString).length)
            else { return }
            view.textStorage.replaceCharacters(in: edit.range, with: edit.text)
            view.selectedRange = NSRange(
                location: edit.range.location + (edit.text as NSString).length, length: 0)
            parent.text = view.text
            restyle()
        }
    }
}

/// Lets the screen reach the editor's coordinator.
///
/// A box rather than a binding, because the actions belong to a UIKit object the SwiftUI
/// view does not own and must not copy.
@MainActor
final class EditorHandle {
    var insert: ((MarkdownBlock) -> Void)?
    var close: (() -> Void)?
}

/// The block menu on a phone: a row above the keyboard.
struct SlashBar: View {
    let query: String
    let pick: (MarkdownBlock) -> Void
    let dismiss: () -> Void

    private var blocks: [MarkdownBlock] { MarkdownBlock.matching(query) }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            if blocks.isEmpty {
                Text("No matches")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(blocks) { block in
                            Button {
                                pick(block)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: block.symbol).font(.system(size: 12))
                                    Text(block.name).font(.subheadline)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(Color(.secondarySystemBackground)))
                            }
                            .buttonStyle(.plain)
                        }
                        Button(action: dismiss) {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(10)
                                .background(Circle().fill(Color(.secondarySystemBackground)))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
        .background(Color(.systemBackground))
    }
}
