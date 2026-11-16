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
    /// Styles the note, or just the lines an edit touched.
    ///
    /// `edited` is what changed; nil means everything, which is what a note being opened
    /// needs. Passing the edit matters more than it looks: this used to restyle the whole
    /// document on every keystroke, which measured 11ms in a 600 line note against a 16ms
    /// frame, so a long meeting note stuttered as it was typed into.
    ///
    /// Restyling a subset is only safe because nothing here spans lines. Headings, quotes,
    /// bullets, to-dos and dividers are each a property of one line, and bold and code are
    /// matched within one. If an inline rule ever crosses a newline, this has to go back
    /// to styling everything.
    public static func apply(
        to storage: NSTextStorage, baseFont: PlatformFont, edited: NSRange? = nil
    ) {
        let text = storage.string
        let scope = edited.map { linesAround($0, in: text) }
            ?? NSRange(location: 0, length: (text as NSString).length)

        storage.beginEditing()
        storage.setAttributes([.font: baseFont, .foregroundColor: PlatformInk.label], range: scope)
        (text as NSString).enumerateSubstrings(in: scope, options: .byLines) {
            line, range, _, _ in
            guard let line else { return }
            style(line: line, at: range, in: storage, baseFont: baseFont)
        }
        storage.endEditing()
    }

    /// The whole lines an edit could have changed the look of.
    ///
    /// One character wider at the end before the lines are taken. Typing Return splits a
    /// line in two and the new half inherits the old half's attributes, so without the
    /// extra character a heading pressed at its end hands its font to the plain line below
    /// it. Nothing is added at the front: a deletion that merges two lines leaves the
    /// caret inside the merged line, and asking for that line's range already returns all
    /// of it.
    public static func linesAround(_ edited: NSRange, in text: String) -> NSRange {
        let text = text as NSString
        let start = max(0, min(edited.location, text.length))
        let end = min(text.length, start + max(edited.length, 0) + 1)
        return text.lineRange(for: NSRange(location: start, length: max(0, end - start)))
    }

    /// Where the editor should draw, for text the styler has hidden.
    ///
    /// Reads the same lines by the same rules as `apply`, so the shapes land exactly on
    /// the characters that were made invisible.
    public static func decorations(in text: String) -> [MarkdownDecoration] {
        var found: [MarkdownDecoration] = []
        let string = text as NSString

        // Scanned rather than enumerated, and most lines never become a `String` at all.
        // This runs on every keystroke over the whole note, because every offset after an
        // edit has moved, so it has to be cheap: enumerating lines and asking each one
        // measured 7.6ms in a long note, which is half a frame spent on the answer "no".
        var lineStart = 0
        var index = 0
        for unit in text.utf16 {
            if unit == 0x0A {
                consider(NSRange(location: lineStart, length: index - lineStart),
                         in: string, into: &found)
                lineStart = index + 1
            }
            index += 1
        }
        consider(NSRange(location: lineStart, length: index - lineStart), in: string, into: &found)
        return found
    }

    /// Adds the decoration this line asks for, if any.
    ///
    /// The first character that is not a space decides whether the line is worth reading
    /// properly. A checkbox opens with a bullet and a divider with a rule mark, so every
    /// heading, quote and sentence in the note is dismissed without being copied out of
    /// the storage.
    private static func consider(
        _ line: NSRange, in string: NSString, into found: inout [MarkdownDecoration]
    ) {
        guard line.length >= 3 else { return }
        var first: unichar = 0
        for offset in 0..<line.length {
            let unit = string.character(at: line.location + offset)
            if unit != 0x20 { first = unit; break }
        }
        // "-", "*", "_"
        guard first == 0x2D || first == 0x2A || first == 0x5F else { return }

        let content = string.substring(with: line)
        if MarkdownSyntax.isDivider(content) {
            found.append(.rule(line))
        } else if let todo = MarkdownSyntax.todo(of: content) {
            found.append(.checkbox(
                NSRange(location: line.location + todo.indent,
                        length: (todo.marker as NSString).length),
                isDone: todo.isDone))
        }
    }

    private static func style(
        line: String, at range: NSRange, in storage: NSTextStorage, baseFont: PlatformFont
    ) {
        block(line: line, at: range, in: storage, baseFont: baseFont)
        hang(line, at: range, in: storage, baseFont: baseFont)
        // After the block rules and outside them, because every one of them can contain an
        // address. A to-do and a heading both return early below, and a link in either used
        // to come out as plain text for no reason a reader could see.
        links(in: line, at: range, storage: storage, baseFont: baseFont)
    }

    /// Starts a wrapped line where the words start, not where the marker does.
    ///
    /// A list item longer than the line used to wrap back to the margin, so its second
    /// line sat under the bullet instead of under the sentence and read as a new item.
    /// `headIndent` moves every line after the first, and the first line is already placed
    /// by the marker's own characters, so nothing else has to change.
    ///
    /// Measured in the base font rather than counted in characters: `1. ` and `- ` and
    /// `- [ ] ` are different widths, and a tab is whatever the font says it is.
    private static func hang(
        _ line: String, at range: NSRange, in storage: NSTextStorage, baseFont: PlatformFont
    ) {
        // Every list shape at once, including a to-do's whole `- [ ] ` and a quote's `> `,
        // because `markers` already holds them longest-first. Extending the prefix past a
        // to-do's box by hand was written here and deleted: it never ran.
        guard let item = ListContinuation.item(of: line) else { return }
        let prefix = item.indent + item.marker
        let style = NSMutableParagraphStyle()
        style.headIndent = (prefix as NSString)
            .size(withAttributes: [.font: baseFont]).width
        storage.addAttribute(.paragraphStyle, value: style, range: range)
    }

    /// Addresses, in both the shapes `MarkdownSyntax` knows.
    ///
    /// Only what a reader sees is painted. The brackets and the address of a labelled link
    /// are shrunk to nothing instead of being deleted, so the file stays Markdown and the
    /// characters keep their place in it, which is measured in `LinkStylingTests`.
    private static func links(
        in line: String, at range: NSRange, storage: NSTextStorage, baseFont: PlatformFont
    ) {
        for link in MarkdownSyntax.links(in: line) {
            // A link that cannot be opened is not styled as one. Underlining something in
            // link blue that does nothing when clicked is worse than leaving it plain, and
            // an address the note is not allowed to open should not look inviting.
            guard let url = MarkdownSyntax.openable(link.url) else { continue }
            let visible = NSRange(
                location: range.location + link.visible.location, length: link.visible.length)
            // A finished to-do stays looking finished. Its line is already grey and struck
            // through, and painting the link inside it link blue left the one bright thing
            // on the line being the part that was done with. It is still a link; it just
            // does not shout about it until the box is unticked.
            let isFinished = visible.length > 0 && storage.attribute(
                .strikethroughStyle, at: visible.location, effectiveRange: nil) != nil
            storage.addAttributes(isFinished ? [.link: url] : [
                .link: url,
                .foregroundColor: PlatformInk.link,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
            ], range: visible)
            for hidden in link.hidden {
                storage.addAttributes([
                    .font: Self.collapsedFont,
                    .foregroundColor: PlatformColor.clear,
                ], range: NSRange(
                    location: range.location + hidden.location, length: hidden.length))
            }
        }
    }

    /// Hands link painting to the styler, and takes it off the text view.
    ///
    /// A text view paints `.link` ranges itself, from `linkTextAttributes`, on top of
    /// whatever the storage says. That goes unnoticed until a link sits on a finished
    /// to-do: the storage says grey and struck through, the view says link blue anyway,
    /// and the one bright thing left on the line is the part that was done with. Emptying
    /// it leaves one thing deciding how a link looks.
    ///
    /// Found by rendering a note and looking at it. Every attribute was already correct in
    /// the storage, and the storage is not what is on screen.
    #if canImport(AppKit)
    public static func takeOverLinkPainting(of textView: NSTextView) {
        // The cursor is kept, because it is the only thing telling you a word can be
        // clicked before you click it. Colour is the part being taken away.
        textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
    }
    #else
    public static func takeOverLinkPainting(of textView: UITextView) {
        textView.linkTextAttributes = [:]
    }
    #endif

    /// Small enough to take no room, large enough that TextKit still lays it out.
    ///
    /// Clearing the colour alone is what hides a heading's `##`, and it leaves the
    /// characters their full width. That is fine for two hashes and useless for an
    /// address: a hidden `https://…` would sit in the line as a gap the length of itself.
    static let collapsed: CGFloat = 0.01

    /// The font hidden characters are set in, made once.
    ///
    /// Asked for afresh on every match it occasionally came back nil when many notes were
    /// styled on different threads at once, which AppKit reports by aborting. That showed up
    /// in the test run, 1 in about 6, once hiding bold's asterisks multiplied the requests.
    /// A `static let` is created exactly once, safely, before anyone can read it.
    /// Unchecked because fonts are immutable once made, which is what makes sharing one safe.
    nonisolated(unsafe) static let collapsedFont = shared("system collapsed") { PlatformFont.systemFont(ofSize: collapsed) }

    nonisolated(unsafe) private static var fonts: [String: PlatformFont] = [:]
    private static let fontsLock = NSLock()

    /// Every font the styler uses, made once under a lock and then shared.
    ///
    /// AppKit is unreliable at making fonts on several threads at the same moment. Seen in
    /// the test run, where notes are styled in parallel: `monospacedSystemFont` sometimes
    /// returned nil, which aborts the process when it lands in an attribute dictionary, and
    /// with that fixed alone, a bold font sometimes came back without its weight. The editor
    /// styles on the main thread, so this guards tests and any later background styling
    /// rather than a fault anyone has seen in the app. It also stops a new font being asked
    /// for on every line of every keystroke.
    static func shared(_ key: String, _ make: () -> PlatformFont) -> PlatformFont {
        fontsLock.lock()
        defer { fontsLock.unlock() }
        if let font = fonts[key] { return font }
        let font = make()
        fonts[key] = font
        return font
    }

    private static func block(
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
            let markerEnd = todo.indent + markerLength
            storage.addAttributes(
                [.foregroundColor: PlatformColor.clear],
                range: NSRange(location: range.location + todo.indent, length: markerLength))
            let body = NSRange(
                location: range.location + markerEnd, length: range.length - markerEnd)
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
                [.font: Self.shared("system \(heading.size) \(heading.weight.rawValue)") {
                    PlatformFont.systemFont(ofSize: heading.size, weight: heading.weight)
                }],
                range: range)
            // The marker stays in the text but steps out of the way, so the line reads as
            // a heading while remaining Markdown another editor can change.
            storage.addAttributes(
                [.foregroundColor: PlatformInk.tertiary,
                 .font: Self.shared("system \(heading.size * 0.7) regular") {
                     PlatformFont.systemFont(ofSize: heading.size * 0.7, weight: .regular)
                 }],
                range: NSRange(location: range.location, length: markerLength))
            return
        }
        if MarkdownSyntax.isQuote(line) {
            storage.addAttributes([.foregroundColor: PlatformInk.secondary], range: range)
            return
        }
        if MarkdownSyntax.isBullet(line) {
            // Past the indent, so a nested item's dash is dimmed and its indent is not.
            storage.addAttributes(
                [.foregroundColor: PlatformInk.tertiary],
                range: NSRange(location: range.location + MarkdownSyntax.indentLength(of: line), length: 2))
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
        let size = baseFont.pointSize
        // Order matters and the patterns have to exclude each other. Three asterisks is
        // both, two is bold, one is italic; matching italic first would take the inner
        // asterisk of a bold pair and leave the text looking like a typo.
        //
        // `hides` is how many marker characters each side are shrunk to nothing. Bold's
        // are: a `**` pair is two bold characters each side of the phrase meant to stand
        // out, and dimming them, the way a heading's `##` is dimmed, still left them
        // reading as noise. Italic and code keep theirs; only bold was asked for.
        let rules: [(pattern: String, attributes: [NSAttributedString.Key: Any], hides: Int)] = [
            ("\\*\\*\\*(.+?)\\*\\*\\*", [.font: Self.emphasised(baseFont, bold: true, italic: true)], 3),
            ("(?<!\\*)\\*(?!\\*)(.+?)(?<!\\*)\\*(?!\\*)",
             [.font: Self.emphasised(baseFont, bold: false, italic: true)], 0),
            ("(?<!_)_(?!_)(.+?)(?<!_)_(?!_)",
             [.font: Self.emphasised(baseFont, bold: false, italic: true)], 0),
            ("(?<!\\*)\\*\\*(?!\\*)(.+?)(?<!\\*)\\*\\*(?!\\*)",
             [.font: Self.shared("bold \(size)") { PlatformFont.boldSystemFont(ofSize: size) }], 2),
            // Last, so a code span shows exactly what was typed. Its font and colour land
            // over any bold rule that matched inside it, asterisks included.
            ("`(.+?)`", [
                .font: Self.shared("mono \(baseFont.pointSize - 1)") {
                    PlatformFont.monospacedSystemFont(ofSize: baseFont.pointSize - 1, weight: .regular)
                },
                .foregroundColor: PlatformInk.code,
            ], 0),
        ]
        for rule in rules {
            guard let regex = try? NSRegularExpression(pattern: rule.pattern) else { continue }
            let lineRange = NSRange(location: 0, length: (line as NSString).length)
            for match in regex.matches(in: line, range: lineRange) {
                let whole = NSRange(
                    location: range.location + match.range.location, length: match.range.length)
                storage.addAttributes(rule.attributes, range: whole)
                guard rule.hides > 0 else { continue }
                // Shrunk rather than deleted, exactly as a link's address is, so the file
                // stays Markdown and every character keeps its place in it.
                for marker in [
                    NSRange(location: whole.location, length: rule.hides),
                    NSRange(location: NSMaxRange(whole) - rule.hides, length: rule.hides),
                ] {
                    storage.addAttributes([
                        .font: Self.collapsedFont,
                        .foregroundColor: PlatformColor.clear,
                    ], range: marker)
                }
            }
        }
    }
}

extension MarkdownStyler {
    /// The base font, made bold or italic or both.
    ///
    /// Through the descriptor rather than by asking for a named font: the system font has
    /// no italic face under its own name, so `NSFont(name:)` returns nil and the emphasis
    /// silently does not happen.
    static func emphasised(_ font: PlatformFont, bold: Bool, italic: Bool) -> PlatformFont {
        shared("emphasised \(font.fontName) \(font.pointSize) \(bold) \(italic)") {
            makeEmphasised(font, bold: bold, italic: italic)
        }
    }

    private static func makeEmphasised(_ font: PlatformFont, bold: Bool, italic: Bool) -> PlatformFont {
        #if canImport(AppKit)
        var traits: NSFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.bold) }
        if italic { traits.insert(.italic) }
        let descriptor = font.fontDescriptor.withSymbolicTraits(traits)
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
        #else
        var traits: UIFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        guard let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else { return font }
        return UIFont(descriptor: descriptor, size: font.pointSize)
        #endif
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

    /// What an edit touched, worked out from what a text view can actually be asked.
    ///
    /// Not `NSTextStorage.editedRange`. That reads `NSNotFound` by the time the delegate's
    /// `textDidChange` runs, and a range starting at `NSNotFound` clamps to the end of the
    /// note, so the styler restyled the last line on every keystroke and never the line
    /// being typed on. Typing `# ` in front of a word did nothing at all until the note was
    /// closed and opened again.
    ///
    /// The caret and the two lengths are enough: whatever was inserted ends at the caret,
    /// and a deletion leaves the caret on the line the deletion merged.
    public static func edited(caret: Int, lengthBefore: Int, lengthAfter: Int) -> NSRange {
        let inserted = max(0, lengthAfter - lengthBefore)
        let location = max(0, min(caret - inserted, lengthAfter))
        return NSRange(location: location, length: min(inserted, lengthAfter - location))
    }

    /// Wrapping a selection in emphasis, or taking it off again.
    ///
    /// Pressing the shortcut twice puts the text back, which is what makes it a toggle
    /// rather than a one-way trip through nested asterisks.
    ///
    /// With nothing selected it writes the pair and puts the caret between them, so the
    /// gesture works before the words exist as well as after.
    public static func emphasising(
        _ marker: String, in text: String, selection: NSRange
    ) -> MarkdownEdit? {
        let string = text as NSString
        guard selection.location >= 0,
              selection.location + selection.length <= string.length
        else { return nil }
        let marks = (marker as NSString).length

        guard selection.length > 0 else {
            return MarkdownEdit(
                range: NSRange(location: selection.location, length: 0),
                replacement: marker + marker,
                caret: selection.location + marks)
        }

        let selected = string.substring(with: selection)
        // Already emphasised, so take it off.
        if selected.hasPrefix(marker), selected.hasSuffix(marker),
           (selected as NSString).length >= marks * 2 {
            let inner = (selected as NSString)
                .substring(with: NSRange(location: marks, length: (selected as NSString).length - marks * 2))
            return MarkdownEdit(
                range: selection, replacement: inner, caret: selection.location)
        }
        // Or the marks sit just outside the selection, which is what a second press looks
        // like when the selection survived the first one.
        let outer = NSRange(
            location: selection.location - marks, length: selection.length + marks * 2)
        if outer.location >= 0, outer.location + outer.length <= string.length,
           string.substring(with: outer).hasPrefix(marker),
           string.substring(with: outer).hasSuffix(marker) {
            return MarkdownEdit(
                range: outer, replacement: selected, caret: outer.location)
        }
        return MarkdownEdit(
            range: selection,
            replacement: marker + selected + marker,
            caret: selection.location + marks + selection.length + marks)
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
        let box = lineWithBreak.location + todo.indent + (todo.marker as NSString).length - 2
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
    ) -> MarkdownEdit? {
        guard slash >= 0, caret >= slash, caret <= length else { return nil }
        return MarkdownEdit(
            range: NSRange(location: slash, length: caret - slash),
            replacement: block.prefix,
            caret: slash + (block.prefix as NSString).length)
    }
}
