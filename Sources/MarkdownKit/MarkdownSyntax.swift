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
    /// All bold. A heading that is merely a bit larger reads as emphasis rather than as a
    /// division of the note, and the sizes here are close enough together that weight is
    /// what actually separates them from the body.
    public static let headings: [Heading] = [
        Heading(marker: "### ", size: 16, weight: .bold),
        Heading(marker: "## ", size: 20, weight: .bold),
        Heading(marker: "# ", size: 26, weight: .bold),
    ]

    public static func heading(of line: String) -> Heading? {
        headings.first { line.hasPrefix($0.marker) }
    }

    public static func isQuote(_ line: String) -> Bool { line.hasPrefix("> ") }

    /// A checkbox line, and whether it is ticked.
    public struct Todo: Sendable, Equatable {
        /// The `- [ ]` that makes it one, without the space that follows.
        ///
        /// The space is left out so it stays visible: the marker is hidden on screen and
        /// the box is drawn in its place, and a hidden space is the gap between the box
        /// and the words.
        public let marker: String
        public let isDone: Bool
        /// How far the marker is indented, in UTF-16 units, so a nested to-do's box lands
        /// on its marker rather than at the start of the line.
        public let indent: Int

        public init(marker: String, isDone: Bool, indent: Int = 0) {
            self.marker = marker
            self.isDone = isDone
            self.indent = indent
        }
    }

    /// The spaces and tabs a line opens with, as a UTF-16 length.
    ///
    /// A nested list item is indented under its parent, and every list rule reads past
    /// this first. Reading only lines that began with the marker left nested bullets in
    /// full ink and nested to-dos as raw brackets.
    static func indentLength(of line: String) -> Int {
        (String(line.prefix { $0 == " " || $0 == "\t" }) as NSString).length
    }

    /// Reads a to-do out of a line, or nil when it is an ordinary bullet.
    ///
    /// Anything between the brackets other than a space or an x is not a to-do. A line
    /// like `- [see notes]` is a bullet that happens to open with a bracket, and treating
    /// it as a checkbox would hide the words inside it.
    public static func todo(of line: String) -> Todo? {
        let indent = indentLength(of: line)
        let line = (line as NSString).substring(from: indent)
        guard let bullet = ["- ", "* "].first(where: { line.hasPrefix($0) }) else { return nil }
        let rest = line.dropFirst(bullet.count)
        guard rest.count >= 3, rest.first == "[", rest.dropFirst(2).first == "]" else { return nil }
        // Taken from the line rather than rebuilt, so the marker is always exactly the
        // text it describes. `- [X]` and `- [x]` are both done, and a rebuilt marker
        // would quietly disagree with one of them about what is on screen.
        let marker = String(line.prefix(bullet.count + 3))
        switch rest.dropFirst().first {
        case " ": return Todo(marker: marker, isDone: false, indent: indent)
        case "x", "X": return Todo(marker: marker, isDone: true, indent: indent)
        default: return nil
        }
    }

    /// A thematic break: the line that should read as a rule across the note.
    ///
    /// Three or more of one character from `-*_`, spaces ignored, which is what CommonMark
    /// says and what every other editor will agree with when it opens the file. Checked
    /// before bullets, because `- - -` is a rule and `- ` is a bullet, and the rule wins.
    public static func isDivider(_ line: String) -> Bool {
        let bare = line.filter { !$0.isWhitespace }
        guard bare.count >= 3, let first = bare.first, "-*_".contains(first) else { return false }
        return bare.allSatisfy { $0 == first }
    }

    public static func isBullet(_ line: String) -> Bool {
        let rest = (line as NSString).substring(from: indentLength(of: line))
        return rest.hasPrefix("- ") || rest.hasPrefix("* ")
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
