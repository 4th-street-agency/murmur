#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Foundation

/// Something the editor draws that no font can express.
///
/// A checkbox and a rule are shapes, not letters, so the styler cannot produce them by
/// setting attributes. It hides the characters instead and says here where the shapes go,
/// and the text view draws them. The two halves belong together: hide the marker without
/// drawing, and the line looks blank.
public enum MarkdownDecoration: Sendable, Equatable {
    /// A box, over the `- [ ]` that has been hidden to make room for it.
    case checkbox(NSRange, isDone: Bool)
    /// A rule across the note, over the `---` that has been hidden.
    case rule(NSRange)
}

/// Applies Markdown styling to text storage.
///
/// Takes an `NSTextStorage` rather than living inside the text view, so it can be
/// exercised without a window on screen. The editor's behaviour used to be reachable only
/// by typing into the running app, which meant verifying it required taking over the
/// machine, and a bug that made the editor refuse every keystroke went unnoticed until
/// someone did.
public enum MarkdownStyler {
    public static func apply(to storage: NSTextStorage, baseFont: PlatformFont) {
        let text = storage.string
        let full = NSRange(location: 0, length: (text as NSString).length)

        storage.beginEditing()
        storage.setAttributes([.font: baseFont, .foregroundColor: PlatformInk.label], range: full)
        (text as NSString).enumerateSubstrings(in: full, options: .byLines) { line, range, _, _ in
            guard let line else { return }
            style(line: line, at: range, in: storage, baseFont: baseFont)
        }
        storage.endEditing()
    }

    /// Where the editor should draw, for text the styler has hidden.
    ///
    /// Reads the same lines by the same rules as `apply`, so the shapes land exactly on
    /// the characters that were made invisible.
    public static func decorations(in text: String) -> [MarkdownDecoration] {
        var found: [MarkdownDecoration] = []
        let full = NSRange(location: 0, length: (text as NSString).length)
        (text as NSString).enumerateSubstrings(in: full, options: .byLines) { line, range, _, _ in
            guard let line else { return }
            if MarkdownSyntax.isDivider(line) {
                found.append(.rule(range))
            } else if let todo = MarkdownSyntax.todo(of: line) {
                found.append(.checkbox(
                    NSRange(location: range.location, length: (todo.marker as NSString).length),
                    isDone: todo.isDone))
            }
        }
        return found
    }

    private static func style(
        line: String, at range: NSRange, in storage: NSTextStorage, baseFont: PlatformFont
    ) {
        // Before headings and bullets both: `---` is neither, and `- - -` would read as a
        // bullet if it were asked second.
        if MarkdownSyntax.isDivider(line) {
            // The dashes stay in the file and keep their place in the line, so the caret
            // still lands on them, but the rule drawn over them is what is read.
            storage.addAttributes([.foregroundColor: PlatformColor.clear], range: range)
            return
        }
        if let todo = MarkdownSyntax.todo(of: line) {
            let markerLength = (todo.marker as NSString).length
            storage.addAttributes(
                [.foregroundColor: PlatformColor.clear],
                range: NSRange(location: range.location, length: markerLength))
            let body = NSRange(
                location: range.location + markerLength, length: range.length - markerLength)
            if todo.isDone, body.length > 0 {
                storage.addAttributes([
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: PlatformInk.tertiary,
                ], range: body)
            }
            return
        }
        if let heading = MarkdownSyntax.heading(of: line) {
            let markerLength = (heading.marker as NSString).length
            storage.addAttributes(
                [.font: PlatformFont.systemFont(ofSize: heading.size, weight: heading.weight)],
                range: range)
            // The marker stays in the text but steps out of the way, so the line reads as
            // a heading while remaining Markdown another editor can change.
            storage.addAttributes(
                [.foregroundColor: PlatformInk.tertiary,
                 .font: PlatformFont.systemFont(ofSize: heading.size * 0.7, weight: .regular)],
                range: NSRange(location: range.location, length: markerLength))
            return
        }
        if MarkdownSyntax.isQuote(line) {
            storage.addAttributes([.foregroundColor: PlatformInk.secondary], range: range)
            return
        }
        if MarkdownSyntax.isBullet(line) {
            storage.addAttributes(
                [.foregroundColor: PlatformInk.tertiary],
                range: NSRange(location: range.location, length: 2))
        }
        inline(in: line, at: range, storage: storage, baseFont: baseFont)
    }

    /// Bold and code, without a Markdown parser.
    ///
    /// Paired markers on one line only. A parser would also have to decide what
    /// half-finished emphasis means, and while someone is mid-word the answer is "nothing
    /// yet", which is what failing to match already gives.
    private static func inline(
        in line: String, at range: NSRange, storage: NSTextStorage, baseFont: PlatformFont
    ) {
        let rules: [(pattern: String, attributes: [NSAttributedString.Key: Any])] = [
            ("\\*\\*(.+?)\\*\\*", [.font: PlatformFont.boldSystemFont(ofSize: baseFont.pointSize)]),
            ("`(.+?)`", [
                .font: PlatformFont.monospacedSystemFont(ofSize: baseFont.pointSize - 1, weight: .regular),
                .foregroundColor: PlatformInk.code,
            ]),
        ]
        for rule in rules {
            guard let regex = try? NSRegularExpression(pattern: rule.pattern) else { continue }
            let lineRange = NSRange(location: 0, length: (line as NSString).length)
            for match in regex.matches(in: line, range: lineRange) {
                storage.addAttributes(rule.attributes, range: NSRange(
                    location: range.location + match.range.location, length: match.range.length))
            }
        }
    }
}

/// One change to the note: what to replace, what to put there, and where the caret lands.
public struct MarkdownEdit: Sendable, Equatable {
    public let range: NSRange
    public let replacement: String
    /// Where the caret should be afterwards, in the text as it will be.
    ///
    /// Carried with the edit rather than worked out by the caller, because every caller
    /// would work it out the same way and one of them would get it wrong. A heading
    /// applied to a line the caret is in the middle of has to keep the caret next to the
    /// same word, not send it to the end of the line.
    public let caret: Int

    public init(range: NSRange, replacement: String, caret: Int) {
        self.range = range
        self.replacement = replacement
        self.caret = caret
    }
}

/// What picking a block does to the text.
public enum MarkdownEditing {
    /// Applying a block to the line the caret is on.
    ///
    /// Swaps whatever prefix the line already has for this one, so picking Heading 2 on a
    /// bulleted line gives a heading rather than a bulleted heading, and picking Text
    /// gives the words back with nothing in front of them.
    ///
    /// A divider and a code fence are not prefixes, so they are inserted after the line
    /// instead of replacing what starts it.
    public static func applying(_ block: MarkdownBlock, to text: String, caret: Int)
        -> MarkdownEdit?
    {
        let text = text as NSString
        guard caret >= 0, caret <= text.length else { return nil }
        let lineWithBreak = text.lineRange(for: NSRange(location: caret, length: 0))
        let line = text.substring(with: lineWithBreak)
        let content = line.hasSuffix("\n") ? String(line.dropLast()) : line
        let contentLength = (content as NSString).length

        guard block.isLinePrefix else {
            // On its own line, under the one being written. An empty line takes it
            // directly; anything else gets a newline first so the rule is not swallowed
            // into the sentence above it.
            let at = lineWithBreak.location + contentLength
            let replacement = content.isEmpty ? block.prefix : "\n" + block.prefix
            return MarkdownEdit(
                range: NSRange(location: at, length: 0),
                replacement: replacement,
                caret: at + (replacement as NSString).length)
        }

        let existing = MarkdownBlock.current(of: content).prefix
        let existingLength = (existing as NSString).length
        let wantedLength = (block.prefix as NSString).length
        // The caret keeps its place among the words, so applying a heading to a line
        // being typed does not throw the cursor to the front of it.
        let offset = max(caret - lineWithBreak.location, existingLength) - existingLength
        return MarkdownEdit(
            range: NSRange(location: lineWithBreak.location, length: existingLength),
            replacement: block.prefix,
            caret: lineWithBreak.location + wantedLength + offset)
    }

    /// Ticking or unticking the box on the line at `location`.
    ///
    /// Nil when that line has no box, so a tap that lands nowhere changes nothing rather
    /// than rewriting a character at a guess.
    public static func toggledBox(in text: String, at location: Int) -> MarkdownEdit? {
        let text = text as NSString
        guard location >= 0, location <= text.length else { return nil }
        let lineWithBreak = text.lineRange(for: NSRange(location: location, length: 0))
        let line = text.substring(with: lineWithBreak)
        let content = line.hasSuffix("\n") ? String(line.dropLast()) : line
        guard let todo = MarkdownSyntax.todo(of: content) else { return nil }

        // The character between the brackets: past the bullet and its space, past the
        // opening bracket.
        let box = lineWithBreak.location + (todo.marker as NSString).length - 2
        return MarkdownEdit(
            range: NSRange(location: box, length: 1),
            replacement: todo.isDone ? " " : "x",
            // Left where it was. A tick is not a typing gesture and should not move the
            // caret into the line that was tapped.
            caret: location)
    }

    /// The range to replace and what to put there, or nil when the numbers disagree.
    ///
    /// Everything from the slash to the caret goes, which is the slash and whatever was
    /// typed to filter. Returning nil rather than clamping, because a caret behind its own
    /// slash means something has already gone wrong and guessing would hide it.
    public static func replacement(
        for block: MarkdownBlock, slashAt slash: Int, caret: Int, length: Int
    ) -> (range: NSRange, text: String)? {
        guard slash >= 0, caret >= slash, caret <= length else { return nil }
        return (NSRange(location: slash, length: caret - slash), block.prefix)
    }
}
