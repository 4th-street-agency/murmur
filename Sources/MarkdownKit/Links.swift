import Foundation

extension MarkdownSyntax {
    /// An address in a note, and how it should be shown.
    ///
    /// Two shapes read as one thing here. A bare `https://…` is its own label, and a
    /// `[label](address)` shows the label and puts the address out of the way. The file
    /// keeps whichever was written, so a note is still Markdown that Obsidian, or an agent
    /// through the MCP, reads without knowing anything about this.
    public struct Link: Sendable, Equatable {
        /// The whole construct as it sits in the file, brackets and all.
        public let range: NSRange
        /// The part a reader sees and clicks.
        public let visible: NSRange
        /// The parts to collapse out of the way. Empty for a bare address.
        public let hidden: [NSRange]
        /// Where it goes, ready for `URL(string:)`.
        public let url: String

        public init(range: NSRange, visible: NSRange, hidden: [NSRange], url: String) {
            self.range = range
            self.visible = visible
            self.hidden = hidden
            self.url = url
        }
    }

    /// `[label](address)`, with one level of brackets allowed inside the address so that
    /// a Wikipedia title like `Foo_(bar)` survives being linked.
    private static let labelledLink = try? NSRegularExpression(
        pattern: #"\[([^\]\n]*)\]\(([^\s()]*(?:\([^\s()]*\)[^\s()]*)*)\)"#)

    /// A bare address. A scheme, or a `www.` that is followed by a real domain, so the
    /// word "www." on its own is not mistaken for somewhere to go.
    private static let bareLink = try? NSRegularExpression(
        pattern: #"(?:https?://|www\.[^\s<>\[\]()]*\.[A-Za-z]{2})[^\s<>\[\]]*"#)

    /// Every address in one line, in the order they appear.
    ///
    /// Labelled links are taken first and their ground is then off limits, because the
    /// address inside one is already spoken for: finding it again as a bare link would
    /// style the same characters twice and offer two different things to click.
    public static func links(in line: String) -> [Link] {
        let text = line as NSString
        let whole = NSRange(location: 0, length: text.length)
        var found: [Link] = []

        for match in labelledLink?.matches(in: line, range: whole) ?? [] {
            let label = match.range(at: 1)
            let address = match.range(at: 2)
            guard address.length > 0 else { continue }
            // An empty label would render as nothing at all: a link you cannot see is a
            // link you cannot click, so it stays as written instead.
            guard label.length > 0 else { continue }
            found.append(Link(
                range: match.range,
                visible: label,
                hidden: [
                    NSRange(location: match.range.location, length: 1),
                    NSRange(
                        location: label.location + label.length,
                        length: match.range.location + match.range.length
                            - (label.location + label.length)),
                ],
                url: text.substring(with: address)))
        }

        for match in bareLink?.matches(in: line, range: whole) ?? [] {
            guard !found.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 })
            else { continue }
            let trimmed = trimmingTail(match.range, in: text)
            guard trimmed.length > 0 else { continue }
            let address = text.substring(with: trimmed)
            found.append(Link(
                range: trimmed, visible: trimmed, hidden: [],
                url: address.hasPrefix("www.") ? "https://\(address)" : address))
        }

        return found.sorted { $0.range.location < $1.range.location }
    }

    /// Punctuation that ended the sentence rather than the address.
    ///
    /// A full stop after a link is almost never part of it, and a closing bracket only is
    /// when something opened it, so `(see https://example.com)` links the address and
    /// leaves the bracket to the sentence.
    private static func trimmingTail(_ range: NSRange, in text: NSString) -> NSRange {
        var range = range
        while range.length > 0 {
            let last = text.substring(with: NSRange(location: range.location + range.length - 1, length: 1))
            if ".,;:!?'\"".contains(last) {
                range.length -= 1
                continue
            }
            if last == ")" {
                let body = text.substring(with: range)
                if body.filter({ $0 == "(" }).count < body.filter({ $0 == ")" }).count {
                    range.length -= 1
                    continue
                }
            }
            break
        }
        return range
    }

    /// An address that may be handed to the system, or nil.
    ///
    /// Notes are not only written in this app. An agent writes to the vault through the
    /// MCP and files sync in from elsewhere, so a link's scheme is something the note
    /// claims rather than something anyone here chose. The web and mail are what a note
    /// means by a link. Everything else, `file:` and `javascript:` and every app's private
    /// scheme, stays plain text that says exactly what it is instead of becoming one click
    /// from reading a disk or launching something.
    public static func openable(_ url: String) -> URL? {
        guard let url = URL(string: url), let scheme = url.scheme?.lowercased() else { return nil }
        switch scheme {
        case "http", "https": return url.host?.isEmpty == false ? url : nil
        case "mailto": return url.path.contains("@") ? url : nil
        default: return nil
        }
    }

    /// The link under a character of the whole note, if there is one.
    ///
    /// Only the visible part counts. The collapsed address takes no room on screen, so a
    /// click can never land in it, and saying it did would open a link the reader did not
    /// point at.
    public static func link(in text: String, at location: Int) -> Link? {
        let text = text as NSString
        guard location >= 0, location <= text.length else { return nil }
        let line = text.lineRange(for: NSRange(location: min(location, max(0, text.length - 1)), length: 0))
        let offset = line.location
        return links(in: text.substring(with: line)).first {
            NSLocationInRange(location - offset, $0.visible)
        }.map {
            Link(
                range: NSRange(location: $0.range.location + offset, length: $0.range.length),
                visible: NSRange(location: $0.visible.location + offset, length: $0.visible.length),
                hidden: $0.hidden.map { NSRange(location: $0.location + offset, length: $0.length) },
                url: $0.url)
        }
    }
}

extension MarkdownEditing {
    /// Attaching an address to what is selected.
    ///
    /// Nothing selected puts the address in on its own, where it is recognised like any
    /// other address that was typed. A selection becomes the label, so a note can say "the
    /// proposal" and go somewhere, which is the whole reason for the labelled shape.
    ///
    /// A selection already inside a link replaces that link rather than wrapping it. The
    /// brackets of a link are collapsed on screen, so selecting one means selecting the
    /// words a reader can see, and wrapping those would quietly nest a link in a link.
    public static func linking(
        _ url: String, in text: String, selection: NSRange
    ) -> MarkdownEdit? {
        let string = text as NSString
        guard selection.location >= 0, selection.length >= 0,
              selection.location + selection.length <= string.length
        else { return nil }
        // Spaces cannot survive in the bracketed form: the address would end at the first
        // one and the rest would be read as a title. Encoding them keeps the link whole.
        let address = url.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "%20")
        guard !address.isEmpty else { return nil }

        // Where the selection starts is the whole question, and the lookup answers it:
        // it only reports a link when that offset is inside the part a reader can see.
        // A selection starting outside one and running over it is not in it.
        if let existing = MarkdownSyntax.link(in: text, at: selection.location) {
            // A bare address is its own label, so re-pointing it somewhere else means
            // replacing it. Keeping the old address as the new one's label would leave
            // the note reading as a link to a place it no longer goes.
            let replacement = existing.hidden.isEmpty
                ? address
                : "[\(string.substring(with: existing.visible))](\(address))"
            return MarkdownEdit(
                range: existing.range, replacement: replacement,
                caret: existing.range.location + (replacement as NSString).length)
        }

        guard selection.length > 0 else {
            return MarkdownEdit(
                range: selection, replacement: address,
                caret: selection.location + (address as NSString).length)
        }

        let selected = string.substring(with: selection)
        // A label is one line and holds no brackets of its own. Both would break the shape
        // being written, and a link that does not parse is worse than no link at all, so
        // this says no and lets the caller put the address in plainly instead.
        guard !selected.contains("\n"), !selected.contains("["), !selected.contains("]")
        else { return nil }

        let replacement = "[\(selected)](\(address))"
        return MarkdownEdit(
            range: selection, replacement: replacement,
            caret: selection.location + (replacement as NSString).length)
    }
}

extension MarkdownEditing {
    /// Taking the link off some words and leaving the words.
    ///
    /// Only a labelled link can be unlinked, because only a labelled link has anything to
    /// take off. A bare address is its own label: there is no hidden part to remove, and
    /// deleting the words would be deleting the address the note was keeping. So this
    /// answers nil there rather than doing something surprising with it.
    public static func unlinking(in text: String, selection: NSRange) -> MarkdownEdit? {
        let string = text as NSString
        guard selection.location >= 0, selection.length >= 0,
              selection.location + selection.length <= string.length
        else { return nil }
        guard let link = MarkdownSyntax.link(in: text, at: selection.location),
              !link.hidden.isEmpty
        else { return nil }

        let label = string.substring(with: link.visible)
        return MarkdownEdit(
            range: link.range, replacement: label,
            caret: link.range.location + (label as NSString).length)
    }
}

/// A link's place in a whole note, ready for a view to hit test against.
public struct PlacedLink: Sendable, Equatable {
    /// What a reader sees and clicks, in the note's own offsets.
    public let visible: NSRange
    /// The whole construct, which is what removing the link replaces.
    public let whole: NSRange
    public let url: URL
}

extension MarkdownStyler {
    /// Every link in a note, with absolute ranges.
    ///
    /// Worked out once when the text changes, not when the mouse moves. Hit testing runs
    /// inside the display cycle and asking the layout manager to turn a point into a
    /// character there walks a line-fragment list that may not exist yet, which threw
    /// `NSRangeException` and took the app down on opening a note. A view that already
    /// knows the ranges never has to ask.
    public static func links(in text: String) -> [PlacedLink] {
        let string = text as NSString
        var found: [PlacedLink] = []
        var start = 0
        var index = 0
        func consider(_ line: NSRange) {
            guard line.length > 0 else { return }
            let content = string.substring(with: line)
            // Cheap rejection first: a line with no colon and no dot holds no address and
            // no label, and this runs over the whole note on every edit.
            guard content.contains(":") || content.contains("](") else { return }
            for link in MarkdownSyntax.links(in: content) {
                guard let url = MarkdownSyntax.openable(link.url) else { continue }
                found.append(PlacedLink(
                    visible: NSRange(
                        location: line.location + link.visible.location, length: link.visible.length),
                    whole: NSRange(
                        location: line.location + link.range.location, length: link.range.length),
                    url: url))
            }
        }
        for unit in text.utf16 {
            if unit == 0x0A {
                consider(NSRange(location: start, length: index - start))
                start = index + 1
            }
            index += 1
        }
        consider(NSRange(location: start, length: index - start))
        return found
    }
}

