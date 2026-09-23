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

    /// Nothing here is clickable. The text underneath is.
    override public func hitTest(_ point: NSPoint) -> NSView? { nil }

    override public func draw(_ dirtyRect: NSRect) {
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
    private func rect(of range: NSRange) -> NSRect? {
        guard let textView,
              let layout = textView.layoutManager,
              let container = textView.textContainer
        else { return nil }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var box = layout.boundingRect(forGlyphRange: glyphs, in: container)
        guard !box.isEmpty else { return nil }
        box.origin.x += textView.textContainerOrigin.x
        box.origin.y += textView.textContainerOrigin.y
        return box
    }

    private func drawCheckbox(over area: NSRect, isDone: Bool) {
        let side = min(14, max(10, area.height - 3))
        let box = NSRect(
            x: area.minX, y: (area.midY - side / 2).rounded(), width: side, height: side)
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
        // Nothing here is tappable. The text underneath is.
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("not from a nib") }

    override public func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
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
    private func area(of range: NSRange) -> CGRect? {
        guard let textView else { return nil }
        let layout = textView.layoutManager
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var box = layout.boundingRect(forGlyphRange: glyphs, in: textView.textContainer)
        guard !box.isEmpty else { return nil }
        box.origin.x += textView.textContainerInset.left
        box.origin.y += textView.textContainerInset.top
        return box
    }

    private func drawCheckbox(over area: CGRect, isDone: Bool, in context: CGContext) {
        let side = min(18, max(13, area.height - 4))
        let box = CGRect(
            x: area.minX, y: (area.midY - side / 2).rounded(), width: side, height: side)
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
    }
}

#endif
