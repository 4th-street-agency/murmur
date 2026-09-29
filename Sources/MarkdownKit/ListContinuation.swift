import Foundation

/// What pressing Return should do inside a list.
///
/// A list you have to restart on every line is not a list, it is typing dashes. So Return
/// carries the marker down to the next line, and a second Return on the empty item takes
/// it off again, which is how every editor that has lists behaves and is what makes the
/// gesture learnable without being told.
public enum ListContinuation {
    /// The markers that carry down. Headings deliberately do not: the line after a heading
    /// is the paragraph under it, never another heading.
    ///
    /// Longest first, so a to-do is not mistaken for the bullet it starts with.
    static let markers = ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] ", "- ", "* ", "> "]

    /// What one line of a list is made of.
    public struct Item: Sendable, Equatable {
        /// Whatever the line is indented by, kept so a nested list stays nested.
        public let indent: String
        /// The marker itself, without the indent.
        public let marker: String
        /// What comes after the marker. Empty means the writer is done with the list.
        public let content: String

        /// The marker the next line should get.
        ///
        /// A numbered list counts on. A finished to-do starts the next one unticked,
        /// because carrying the tick down would mark work done that nobody has done.
        public var next: String {
            guard let number = Int(marker.prefix(while: \.isNumber)), !marker.isEmpty,
                  marker.contains(". ")
            else {
                let lowered = marker.lowercased()
                if lowered == "- [x] " { return "- [ ] " }
                if lowered == "* [x] " { return "* [ ] " }
                return marker
            }
            return "\(number + 1). "
        }
    }

    /// Reads a list line, or nil when the line is not one.
    public static func item(of line: String) -> Item? {
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        let rest = String(line.dropFirst(indent.count))

        if let marker = markers.first(where: { rest.hasPrefix($0) }) {
            return Item(indent: indent, marker: marker, content: String(rest.dropFirst(marker.count)))
        }
        // "1. ", "2. ", and so on. Written out rather than added to `markers`, which are
        // fixed strings, because the number is whatever the writer got up to.
        let digits = rest.prefix(while: \.isNumber)
        if !digits.isEmpty, rest.dropFirst(digits.count).hasPrefix(". ") {
            let marker = String(digits) + ". "
            return Item(indent: indent, marker: marker, content: String(rest.dropFirst(marker.count)))
        }
        return nil
    }

    /// One level of nesting. Two spaces, which is what CommonMark counts and what every
    /// other editor writes.
    public static let step = "  "

    /// What Tab or Shift-Tab should do on the line the caret is on.
    ///
    /// Only inside a list. Tab in a paragraph is a tab, and an editor that swallowed it to
    /// indent prose would be taking a key away to do something nobody asked for.
    public static func indent(
        in text: String, caret: Int, outward: Bool = false
    ) -> MarkdownEdit? {
        let string = text as NSString
        guard caret >= 0, caret <= string.length else { return nil }
        let lineRange = string.lineRange(for: NSRange(location: caret, length: 0))
        let full = string.substring(with: lineRange)
        let line = full.hasSuffix("\n") ? String(full.dropLast()) : full
        guard let item = item(of: line) else { return nil }

        guard outward else {
            return MarkdownEdit(
                range: NSRange(location: lineRange.location, length: 0),
                replacement: step,
                caret: caret + (step as NSString).length)
        }
        // Nothing to give back. Refused rather than silently doing nothing, so the caller
        // lets Shift-Tab do whatever it would otherwise do.
        guard item.indent.hasPrefix(step) else { return nil }
        let removed = (step as NSString).length
        return MarkdownEdit(
            range: NSRange(location: lineRange.location, length: removed),
            replacement: "",
            caret: max(lineRange.location, caret - removed))
    }

    /// What Return should do, or nil to let it do the ordinary thing.
    ///
    /// Two outcomes. On an item with something written on it, the marker is carried to a
    /// new line. On an item with nothing on it, the marker is taken away and the line is
    /// left empty, which is the second press that ends the list.
    public static func returnPressed(in text: String, caret: Int) -> MarkdownEdit? {
        let string = text as NSString
        guard caret >= 0, caret <= string.length else { return nil }
        let lineRange = string.lineRange(for: NSRange(location: caret, length: 0))
        let full = string.substring(with: lineRange)
        let line = full.hasSuffix("\n") ? String(full.dropLast()) : full

        guard let item = item(of: line) else { return nil }

        guard !item.content.trimmingCharacters(in: .whitespaces).isEmpty else {
            // Nothing written on this item, so the writer is leaving the list. The whole
            // line goes, not just the marker: "-   " would otherwise leave its trailing
            // spaces behind, and an empty line with invisible content in it is a line the
            // next paragraph starts indented from. Return is spent doing this rather than
            // adding another empty item.
            return MarkdownEdit(
                range: NSRange(location: lineRange.location, length: (line as NSString).length),
                replacement: "",
                caret: lineRange.location)
        }

        let carried = "\n" + item.indent + item.next
        return MarkdownEdit(
            range: NSRange(location: caret, length: 0),
            replacement: carried,
            caret: caret + (carried as NSString).length)
    }
}
