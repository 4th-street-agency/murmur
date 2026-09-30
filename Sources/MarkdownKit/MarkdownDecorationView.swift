#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Foundation

// The shapes the styler cannot make. Kept beside the rule that hides the characters they
// cover, because the two are one feature: `MarkdownStyler` paints a marker transparent and
// this draws over the space it left. Split across two targets, they drifted apart the
// moment one of them changed. Here they can also be rendered and measured in a test, with
// no window and nobody's screen taken over.

#if canImport(AppKit)

/// Draws what a font cannot say: a checkbox over a hidden `- [ ]`, a rule over a hidden
/// `---`.
///
/// A sibling of the text rather than a replacement for it. The characters are still in the
/// storage, still in the file, and still take up their place on the line. `MarkdownStyler`
/// paints them transparent and this draws the shape into the space they left, which is why
/// the caret still moves through a checkbox one character at a time and why the file opens
/// in Obsidian as the Markdown it always was.
///
/// A subview of the text view, so it scrolls with the text without being told to, and
/// transparent to the mouse, so clicking a line still puts the caret in it.
public final class MarkdownDecorationView: NSView {
    override public init(frame: NSRect) { super.init(frame: frame) }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("not from a nib") }

    public weak var textView: NSTextView?
    public var decorations: [MarkdownDecoration] = [] {
        didSet { if decorations != oldValue { needsDisplay = true } }
    }

    /// Matching the text view, so a glyph rectangle can be used as it comes back.
    override public var isFlipped: Bool { true }

    /// Called with the character offset of the box that was clicked.
    public var toggle: ((Int) -> Void)?

    /// Where the links are, worked out when the text changed rather than when the mouse
    /// moved. See `MarkdownStyler.links(in:)` for why that distinction is load-bearing.
    ///
    /// Asking to redraw is what refreshes where a click lands, since that is recorded
    /// while drawing. Without this, adding a link to a note whose checkboxes did not
    /// change would leave the old targets in place until something else redrew.
    public var links: [PlacedLink] = [] {
        didSet { if links != oldValue { needsDisplay = true } }
    }

    /// Called with an address the reader clicked.
    public var follow: ((URL) -> Void)?

    /// A checkbox or a link takes a click. Everywhere else the answer is nil, so the click
    /// reaches the text underneath and puts the caret where it was aimed.
    override public func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return box(at: local) == nil && placed(at: local) == nil ? nil : self
    }

    override public func mouseDown(with event: NSEvent) {
        click(at: convert(event.locationInWindow, from: nil))
    }

    /// Split out from `mouseDown` so a test can click without a window to put a mouse
    /// event into. The wiring from a click to an edit is the part worth checking.
    /// A box is asked about first, though it makes no difference which is: a box is drawn
    /// over a hidden marker and a link is painted on visible words, and no point on a line
    /// is both. Probing one character by character found none, so neither order is a rule.
    func click(at point: NSPoint) {
        if let location = box(at: point) {
            toggle?(location)
            return
        }
        if let url = target(at: point) { follow?(url) }
    }

    /// Where the things that take a click are, as of the last time this view drew.
    ///
    /// Hit testing asks this and nothing else. It must not ask the layout manager, which
    /// is the whole lesson of this file: hit testing runs inside the display cycle, and a
    /// layout manager asked where something is while it is mid-pass walks off the end of
    /// its line fragments and throws `NSRangeException`. That crashed the app on opening
    /// any note holding an address, which meeting notes almost always do. Guarding on
    /// `firstUnlaidCharacterIndex` was tried and is not enough: it reports the text laid
    /// out while the structures behind it are still moving.
    ///
    /// Drawing is the safe place to ask, because `draw` ensures layout before it measures
    /// anything. So drawing records where everything landed and clicking reads the record.
    private var targets: (boxes: [(NSRect, Int)], links: [(NSRect, PlacedLink)]) = ([], [])

    /// Rebuilds that record. Only ever called from `draw`, and from tests standing in for
    /// it, so that every measurement happens where layout is guaranteed.
    func refreshTargets() {
        var boxes: [(NSRect, Int)] = []
        for case let .checkbox(range, _) in decorations {
            guard let area = rect(of: range) else { continue }
            // A little wider than it is drawn. A 14 point square is a small target, and
            // missing it puts the caret in the middle of a marker rather than doing
            // nothing, which reads as the tick being broken.
            boxes.append((Self.boxRect(over: area).insetBy(dx: -4, dy: -4), range.location))
        }
        targets = (boxes, links.compactMap { link in rect(of: link.visible).map { ($0, link) } })
    }

    /// The link under a point, or nil.
    func placed(at point: NSPoint) -> PlacedLink? {
        targets.links.first { $0.0.contains(point) }?.1
    }

    /// The address under a point, or nil.
    func target(at point: NSPoint) -> URL? { placed(at: point)?.url }

    /// Called with an address to put on the pasteboard.
    public var copyLink: ((URL) -> Void)?

    /// Called with a character offset inside a link the reader wants rid of.
    public var removeLink: ((Int) -> Void)?

    /// What was right-clicked, kept between building the menu and choosing from it.
    private var chosen: (url: URL, location: Int)?

    /// The menu for a link, which is also the only way to reach one without opening it.
    ///
    /// A plain click opens, so a link's own words cannot be clicked into or dragged
    /// across. Without this there is no way to copy an address or take a link off again
    /// except to arrow into it blind, which is not a way.
    override public func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let link = placed(at: point) else { return nil }
        chosen = (link.url, link.visible.location)

        let menu = NSMenu()
        menu.addItem(withTitle: "Open Link", action: #selector(openChosen), keyEquivalent: "")
        menu.addItem(withTitle: "Copy Link", action: #selector(copyChosen), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Remove Link", action: #selector(removeChosen), keyEquivalent: "")
        for item in menu.items { item.target = self }
        return menu
    }

    @objc private func openChosen() {
        guard let chosen else { return }
        follow?(chosen.url)
    }

    @objc private func copyChosen() {
        guard let chosen else { return }
        copyLink?(chosen.url)
    }

    @objc private func removeChosen() {
        guard let chosen else { return }
        removeLink?(chosen.location)
    }


    /// The character offset of the checkbox drawn under a point, or nil.
    // Internal rather than private so a test can aim at it without a window.
    func box(at point: NSPoint) -> Int? {
        targets.boxes.first { $0.0.contains(point) }?.1
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Before anything is measured. Layout is lazy, so straight after an edit the
        // glyph rectangles still describe the text as it was, and a checkbox drawn from
        // them lands on the line above where its marker now is.
        if let textView, let container = textView.textContainer {
            textView.layoutManager?.ensureLayout(for: container)
        }
        // Here, where layout has just been ensured, and nowhere else.
        refreshTargets()
        for decoration in decorations {
            switch decoration {
            case let .checkbox(range, isDone):
                guard let box = rect(of: range) else { continue }
                drawCheckbox(over: box, isDone: isDone)
            case let .rule(range):
                guard let line = rect(of: range) else { continue }
                drawRule(across: line)
            }
        }
    }

    /// Where a run of characters sits, in this view's coordinates.
    ///
    /// Nil when the run has no box, which happens while the layout manager is still
    /// catching up with an edit. Drawing at the origin instead would put a checkbox in
    /// the corner of the note, so it draws nothing and the next pass gets it right.
    func rect(of range: NSRange) -> NSRect? {
        guard let textView,
              let layout = textView.layoutManager,
              let container = textView.textContainer,
              layout.isLaidOut(range)
        else { return nil }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var box = layout.boundingRect(forGlyphRange: glyphs, in: container)
        guard !box.isEmpty else { return nil }
        box.origin.x += textView.textContainerOrigin.x
        box.origin.y += textView.textContainerOrigin.y
        return box
    }

    /// Where the box is drawn inside the space its marker left.
    ///
    /// One place, used by the drawing and by the hit test both. Two copies of this sum
    /// drifting apart is a checkbox that ticks when you click just beside it.
    static func boxRect(over area: NSRect) -> NSRect {
        let side = min(14, max(10, area.height - 3))
        return NSRect(
            x: area.minX, y: (area.midY - side / 2).rounded(), width: side, height: side)
    }

    private func drawCheckbox(over area: NSRect, isDone: Bool) {
        let box = Self.boxRect(over: area)
        let side = box.width
        let outline = NSBezierPath(
            roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.5, yRadius: 3.5)

        guard isDone else {
            NSColor.tertiaryLabelColor.setStroke()
            outline.lineWidth = 1
            outline.stroke()
            return
        }
        NSColor.controlAccentColor.setFill()
        outline.fill()

        // Drawn in a flipped view, so the bottom of the tick is the largest y.
        let tick = NSBezierPath()
        tick.move(to: NSPoint(x: box.minX + side * 0.26, y: box.minY + side * 0.52))
        tick.line(to: NSPoint(x: box.minX + side * 0.43, y: box.minY + side * 0.69))
        tick.line(to: NSPoint(x: box.minX + side * 0.76, y: box.minY + side * 0.32))
        tick.lineWidth = 1.7
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        NSColor.white.setStroke()
        tick.stroke()
    }

    /// A rule the width of the note, not the width of the three dashes that asked for it.
    private func drawRule(across area: NSRect) {
        let inset = textView?.textContainerOrigin.x ?? 0
        // Half a point off the pixel grid, so a one point line stays one point.
        let y = area.midY.rounded() + 0.5
        let line = NSBezierPath()
        line.move(to: NSPoint(x: inset, y: y))
        line.line(to: NSPoint(x: bounds.width - inset, y: y))
        line.lineWidth = 1
        NSColor.separatorColor.setStroke()
        line.stroke()
    }
}

#else

/// Draws what a font cannot say: a checkbox over a hidden `- [ ]`, a rule over a hidden
/// `---`. The Mac's `MarkdownDecorationView`, in UIKit.
///
/// The characters are still in the storage and still in the file. `MarkdownStyler` paints
/// them transparent and this draws the shape into the space they left, so the caret still
/// moves through a checkbox one character at a time and the note is still Markdown.
///
/// A subview of the text view, which is a scroll view, so it scrolls with the text. Its
/// height has to be set by hand as the note grows: a scroll view's subviews live in its
/// content, and nothing resizes them when the content does.
public final class MarkdownDecorationView: UIView {
    public weak var textView: UITextView?
    public var decorations: [MarkdownDecoration] = [] {
        didSet { if decorations != oldValue { setNeedsDisplay() } }
    }

    override public init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    /// Called with the character offset of the box that was tapped.
    public var toggle: ((Int) -> Void)?

    /// Where the links are, worked out when the text changed rather than when a finger
    /// arrived. See `MarkdownStyler.links(in:)`. Redrawing is what refreshes where a tap
    /// lands, because that is recorded while drawing.
    public var links: [PlacedLink] = [] {
        didSet { if links != oldValue { setNeedsDisplay() } }
    }

    /// Called with an address the reader tapped.
    public var follow: ((URL) -> Void)?

    /// A checkbox or a link takes a tap. Everywhere else this view is not there as far as
    /// touches are concerned, so the tap reaches the text and moves the caret.
    override public func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        box(at: point) != nil || target(at: point) != nil
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        if let location = box(at: point) {
            toggle?(location)
            return
        }
        if let url = target(at: point) { follow?(url) }
    }

    /// Where the things that take a tap are, as of the last time this view drew. The Mac's
    /// copy carries the reasoning: measuring during a hit test throws, measuring while
    /// drawing does not.
    private var targets: (boxes: [(CGRect, Int)], links: [(CGRect, PlacedLink)]) = ([], [])

    /// Rebuilds that record, from `draw` and from tests standing in for it.
    func refreshTargets() {
        var boxes: [(CGRect, Int)] = []
        for case let .checkbox(range, _) in decorations {
            guard let box = area(of: range) else { continue }
            // A finger is wider than a 14 point square, so the target is too.
            boxes.append((Self.boxRect(over: box).insetBy(dx: -8, dy: -8), range.location))
        }
        targets = (boxes, links.compactMap { link in area(of: link.visible).map { ($0, link) } })
    }

    /// The link under a point, or nil.
    func placed(at point: CGPoint) -> PlacedLink? {
        targets.links.first { $0.0.contains(point) }?.1
    }

    /// The address under a point, or nil.
    func target(at point: CGPoint) -> URL? { placed(at: point)?.url }

    /// The character offset of the checkbox drawn under a point, or nil.
    private func box(at point: CGPoint) -> Int? {
        targets.boxes.first { $0.0.contains(point) }?.1
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("not from a nib") }

    override public func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        // Before anything is measured. Layout is lazy, so straight after an edit the
        // glyph rectangles still describe the text as it was, and a checkbox drawn from
        // them lands on the line above where its marker now is.
        if let textView {
            textView.layoutManager.ensureLayout(for: textView.textContainer)
        }
        // Here, where layout has just been ensured, and nowhere else.
        refreshTargets()
        for decoration in decorations {
            switch decoration {
            case let .checkbox(range, isDone):
                guard let box = area(of: range) else { continue }
                drawCheckbox(over: box, isDone: isDone, in: context)
            case let .rule(range):
                guard let line = area(of: range) else { continue }
                drawRule(across: line, in: context)
            }
        }
    }

    /// Where a run of characters sits, in this view's coordinates.
    ///
    /// Nil when the run has no box, which happens while layout is still catching up with
    /// an edit. Drawing at the origin instead would put a checkbox in the corner of the
    /// note, so it draws nothing and the next pass gets it right.
    func area(of range: NSRange) -> CGRect? {
        guard let textView else { return nil }
        let layout = textView.layoutManager
        guard layout.isLaidOut(range) else { return nil }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var box = layout.boundingRect(forGlyphRange: glyphs, in: textView.textContainer)
        guard !box.isEmpty else { return nil }
        box.origin.x += textView.textContainerInset.left
        box.origin.y += textView.textContainerInset.top
        return box
    }

    /// Where the box is drawn inside the space its marker left.
    ///
    /// One place, used by the drawing and by the hit test both. Two copies of this sum
    /// drifting apart is a checkbox that ticks when you tap just beside it.
    static func boxRect(over area: CGRect) -> CGRect {
        let side = min(18, max(13, area.height - 4))
        return CGRect(
            x: area.minX, y: (area.midY - side / 2).rounded(), width: side, height: side)
    }

    private func drawCheckbox(over area: CGRect, isDone: Bool, in context: CGContext) {
        let box = Self.boxRect(over: area)
        let side = box.width
        let outline = UIBezierPath(
            roundedRect: box.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 4)

        guard isDone else {
            UIColor.tertiaryLabel.setStroke()
            outline.lineWidth = 1.5
            outline.stroke()
            return
        }
        tintColor.setFill()
        outline.fill()

        let tick = UIBezierPath()
        tick.move(to: CGPoint(x: box.minX + side * 0.26, y: box.minY + side * 0.52))
        tick.addLine(to: CGPoint(x: box.minX + side * 0.43, y: box.minY + side * 0.69))
        tick.addLine(to: CGPoint(x: box.minX + side * 0.76, y: box.minY + side * 0.32))
        tick.lineWidth = 2
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        UIColor.white.setStroke()
        tick.stroke()
    }

    /// A rule the width of the note, not the width of the three dashes that asked for it.
    private func drawRule(across area: CGRect, in context: CGContext) {
        let inset = textView?.textContainerInset ?? .zero
        let y = area.midY.rounded() + 0.5
        let line = UIBezierPath()
        line.move(to: CGPoint(x: inset.left, y: y))
        line.addLine(to: CGPoint(x: bounds.width - inset.right, y: y))
        line.lineWidth = 1
        UIColor.separator.setStroke()
        line.stroke()
    }
}

/// A text view that keeps its decorations the size of its text.
///
/// The Mac gets this for free: there the text view is the scrolled document, so its bounds
/// are the content's and an autoresizing mask is enough. A `UITextView` is itself the
/// scroll view, and its bounds are the window onto the text, which move on every scroll.
/// So the overlay is sized here instead, against the height the text actually used.
public final class DecoratedTextView: UITextView {
    public let decorationView = MarkdownDecorationView(frame: .zero)

    override public init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        decorationView.textView = self
        addSubview(decorationView)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("not from a nib") }

    override public func layoutSubviews() {
        super.layoutSubviews()
        let used = layoutManager.usedRect(for: self.textContainer)
        let content = used.maxY + textContainerInset.top + textContainerInset.bottom
        decorationView.frame = CGRect(
            x: 0, y: 0, width: bounds.width, height: max(content, bounds.height))
        decorationView.setNeedsDisplay()
    }
}

#endif


extension NSLayoutManager {
    /// Whether a range has been laid out, asked without causing it to be.
    ///
    /// Hit testing runs inside the display cycle, and a note that has not been laid out
    /// yet has an empty list of line fragments. Asking where a range is walks off the end
    /// of that list and throws `NSRangeException`, which took the app down every time a
    /// note was opened. Every question this view asks of the layout goes through here
    /// first, and the honest answer before a note has been drawn is "not yet": a checkbox
    /// or a link is not clickable for the one frame before it is on screen, which nobody
    /// can aim at anyway.
    func isLaidOut(_ range: NSRange) -> Bool {
        range.location >= 0 && NSMaxRange(range) <= firstUnlaidCharacterIndex()
    }
}
