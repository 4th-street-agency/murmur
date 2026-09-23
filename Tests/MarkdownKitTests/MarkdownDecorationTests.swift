#if canImport(AppKit)
import AppKit
import Foundation
import Testing
@testable import MarkdownKit

/// Renders the editor's decorations without a window.
///
/// The point of the exercise. A checkbox and a rule are pixels, so the only honest way to
/// check them is to look at pixels, and looking used to mean opening the app and taking
/// over the machine. An `NSTextView` lays out and draws perfectly well offscreen.
@MainActor
private func render(_ text: String, width: CGFloat = 320, height: CGFloat = 120)
    -> NSBitmapImageRep
{
    let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    textView.isEditable = true
    textView.isRichText = false
    textView.drawsBackground = true
    textView.backgroundColor = .white
    textView.textContainerInset = NSSize(width: 0, height: 6)
    textView.textContainer?.lineFragmentPadding = 0
    textView.string = text
    MarkdownStyler.apply(to: textView.textStorage!, baseFont: .systemFont(ofSize: 14))

    let decorations = MarkdownDecorationView(frame: textView.bounds)
    decorations.textView = textView
    decorations.decorations = MarkdownStyler.decorations(in: text)
    textView.addSubview(decorations)

    // Forces layout, so the glyph rectangles the decorations are placed on exist.
    textView.layoutManager?.ensureLayout(for: textView.textContainer!)

    let bitmap = textView.bitmapImageRepForCachingDisplay(in: textView.bounds)!
    textView.cacheDisplay(in: textView.bounds, to: bitmap)
    return bitmap
}

/// Whether a pixel is something rather than the white background.
///
/// By distance from white, in colour components, not by brightness. The accent blue a
/// ticked box is filled with is as bright as white in HSB, so a brightness test counted
/// the grey outline of an empty box and missed the solid fill of a full one.
private func isInk(_ colour: NSColor?) -> Bool {
    guard let colour = colour?.usingColorSpace(.sRGB) else { return false }
    return min(colour.redComponent, colour.greenComponent, colour.blueComponent) < 0.95
}

/// How many pixels in a row are not the white background.
@MainActor
private func inkedPixels(_ bitmap: NSBitmapImageRep, row: Int) -> Int {
    (0..<bitmap.pixelsWide).count { isInk(bitmap.colorAt(x: $0, y: row)) }
}

/// The widest run of ink in the image, and which row it was on.
@MainActor
private func widestRow(_ bitmap: NSBitmapImageRep) -> (row: Int, inked: Int) {
    var best = (row: 0, inked: 0)
    for row in 0..<bitmap.pixelsHigh {
        let inked = inkedPixels(bitmap, row: row)
        if inked > best.inked { best = (row, inked) }
    }
    return best
}

@MainActor
@Test func aDividerDrawsARuleAcrossTheNote() {
    let bitmap = render("---")
    let widest = widestRow(bitmap)
    // Three dashes in 14 point text are around 25 points wide. A rule is the note's width.
    #expect(widest.inked > Int(Double(bitmap.pixelsWide) * 0.9),
            "widest inked row was \(widest.inked) of \(bitmap.pixelsWide) pixels")
}

@MainActor
@Test func aNoteWithNoDividerHasNoRuleInIt() {
    // The same measurement on text that should draw nothing wide, so the test above is
    // measuring the rule and not something every rendering would pass.
    let bitmap = render("just some words")
    #expect(widestRow(bitmap).inked < Int(Double(bitmap.pixelsWide) * 0.9))
}

@MainActor
@Test func aTodoDrawsABoxWhereItsMarkerWas() {
    let plain = render("- text here")
    let todo = render("- [ ] text here")
    // Both lines start at the left margin. The to-do has a box drawn in the first few
    // points of it; the bullet has a dash. The box is taller, so it inks more rows.
    func inkedRowsInLeftEdge(_ bitmap: NSBitmapImageRep) -> Int {
        (0..<bitmap.pixelsHigh).count { row in
            (0..<16).contains { isInk(bitmap.colorAt(x: $0, y: row)) }
        }
    }
    #expect(inkedRowsInLeftEdge(todo) > inkedRowsInLeftEdge(plain))
}

/// Ink inside a rectangle given in points, which is the only unit the drawing code knows.
///
/// The bitmap comes back at the display's scale, so a column number taken from the drawing
/// is off by that factor. Asking in points and converting here keeps the two in step.
@MainActor
private func ink(
    in bitmap: NSBitmapImageRep, width: CGFloat, x: ClosedRange<CGFloat>, y: ClosedRange<CGFloat>
) -> Int {
    let scale = CGFloat(bitmap.pixelsWide) / width
    let columns = Int(x.lowerBound * scale)..<min(Int(x.upperBound * scale), bitmap.pixelsWide)
    let rows = Int(y.lowerBound * scale)..<min(Int(y.upperBound * scale), bitmap.pixelsHigh)
    var count = 0
    for row in rows {
        for column in columns where isInk(bitmap.colorAt(x: column, y: row)) {
            count += 1
        }
    }
    return count
}

@MainActor
@Test func aTickedBoxIsFilledAndAnEmptyOneIsNot() {
    let empty = render("- [ ] a task")
    let done = render("- [x] a task")
    // The box is drawn at most 14 points wide, at the left margin of the first line.
    let box: (ClosedRange<CGFloat>, ClosedRange<CGFloat>) = (0...14, 0...26)
    let filled = ink(in: done, width: 320, x: box.0, y: box.1)
    let outlined = ink(in: empty, width: 320, x: box.0, y: box.1)
    #expect(filled > outlined * 2, "filled \(filled) points of ink, outlined \(outlined)")
}

@MainActor
@Test func theMarkersThemselvesAreNotVisibleUnderTheShapes() {
    // The brackets would show through as text if the styler stopped hiding them. Measured
    // between the right edge of the box and where the words begin: inside the marker the
    // styler hid, outside the shape drawn over it, so anything here is a leak.
    let bitmap = render("- [ ] a task")
    let leaked = ink(in: bitmap, width: 320, x: 16...26, y: 0...26)
    #expect(leaked == 0, "\(leaked) pixels of the marker are still visible")
}
#endif
