#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Foundation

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

    private static func style(
        line: String, at range: NSRange, in storage: NSTextStorage, baseFont: PlatformFont
    ) {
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

/// What picking a block from the slash menu does to the text.
public enum MarkdownEditing {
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
