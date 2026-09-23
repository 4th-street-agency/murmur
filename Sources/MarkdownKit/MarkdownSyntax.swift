#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Foundation

/// The decisions the editor makes about a line of Markdown.
///
/// Pulled out of the text view so they can be tested. The editor itself needs a real
/// `NSTextView` on screen to do anything, which makes it the wrong place to put a rule
/// like "a slash after a letter is part of a word, not a menu".
public enum MarkdownSyntax {
    public struct Heading: Sendable, Equatable {
        public let marker: String
        public let size: CGFloat
        public let weight: PlatformFont.Weight
    }

    /// Order does not matter, and that is worth stating because it looks like it should.
    ///
    /// The trailing space is what disambiguates: "### Detail" does not start with "# ",
    /// because its second character is a hash rather than a space. Drop the space from
    /// these markers and the order becomes load-bearing immediately.
    public static let headings: [Heading] = [
        Heading(marker: "### ", size: 16, weight: .semibold),
        Heading(marker: "## ", size: 20, weight: .semibold),
        Heading(marker: "# ", size: 26, weight: .bold),
    ]

    public static func heading(of line: String) -> Heading? {
        headings.first { line.hasPrefix($0.marker) }
    }

    public static func isQuote(_ line: String) -> Bool { line.hasPrefix("> ") }

    public static func isBullet(_ line: String) -> Bool {
        line.hasPrefix("- ") || line.hasPrefix("* ")
    }

    /// Whether a `/` just typed should open the block menu.
    ///
    /// Only where a block could actually begin: at the very start, or after a newline or
    /// a space. Otherwise every URL, date and file path would open a menu mid-word, which
    /// is worse than not having the feature.
    public static func opensBlockMenu(in text: String, caret: Int) -> Bool {
        let text = text as NSString
        guard caret > 0, caret <= text.length else { return false }
        guard text.substring(with: NSRange(location: caret - 1, length: 1)) == "/" else {
            return false
        }
        guard caret > 1 else { return true }
        let before = text.substring(with: NSRange(location: caret - 2, length: 1))
        return before == "\n" || before == " "
    }
}
