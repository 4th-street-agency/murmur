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

// MARK: - Clicking a checkbox

/// The same offscreen text view as `render`, kept whole so its decorations can be asked
/// where they are rather than only drawn.
@MainActor
private func editor(_ text: String, width: CGFloat = 320, height: CGFloat = 120)
    -> MarkdownDecorationView
{
    let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    textView.isRichText = false
    textView.textContainerInset = NSSize(width: 0, height: 6)
    textView.textContainer?.lineFragmentPadding = 0
    textView.string = text
    MarkdownStyler.apply(to: textView.textStorage!, baseFont: .systemFont(ofSize: 14))

    let decorations = MarkdownDecorationView(frame: textView.bounds)
    decorations.textView = textView
    decorations.decorations = MarkdownStyler.decorations(in: text)
    textView.addSubview(decorations)
    textView.layoutManager?.ensureLayout(for: textView.textContainer!)
    // What drawing does, which is where a click's targets are recorded.
    decorations.refreshTargets()
    return decorations
}

/// The middle of the box drawn for the nth checkbox.
@MainActor
private func centreOfBox(_ view: MarkdownDecorationView, _ index: Int) -> NSPoint {
    let boxes = view.decorations.compactMap { decoration -> NSRange? in
        if case let .checkbox(range, _) = decoration { return range }
        return nil
    }
    let area = view.rect(of: boxes[index])!
    let box = MarkdownDecorationView.boxRect(over: area)
    return NSPoint(x: box.midX, y: box.midY)
}

@MainActor
@Test func clickingTheBoxFindsTheLineItBelongsTo() {
    let view = editor("- [ ] one\n- [ ] two")
    #expect(view.box(at: centreOfBox(view, 0)) == 0)
    #expect(view.box(at: centreOfBox(view, 1)) == 10)
}

@MainActor
@Test func clickingTheWordsIsNotClickingTheBox() {
    // Otherwise putting the caret in a to-do would tick it.
    let view = editor("- [ ] a task")
    #expect(view.box(at: NSPoint(x: 120, y: 12)) == nil)
}

@MainActor
@Test func clickingAnotherLineEntirelyFindsNoBox() {
    let view = editor("- [ ] a task\nplain words")
    let below = centreOfBox(view, 0).y + 40
    #expect(view.box(at: NSPoint(x: 6, y: below)) == nil)
}

@MainActor
@Test func theBoxThatIsClickedIsTheBoxThatIsDrawn() {
    // The hit test and the drawing share one rectangle. If they ever stop sharing it, a
    // click lands beside a box that looks like it is under the cursor.
    let view = editor("- [ ] a task")
    let centre = centreOfBox(view, 0)
    #expect(view.box(at: centre) == 0)
    // Well outside the target, including its margin.
    #expect(view.box(at: NSPoint(x: centre.x + 40, y: centre.y)) == nil)
}

@MainActor
@Test func aTickedBoxIsClickableTooSoItCanBeUnticked() {
    let view = editor("- [x] done")
    #expect(view.box(at: centreOfBox(view, 0)) == 0)
}

@MainActor
@Test func whatAClickReturnsIsWhatTheEditWants() {
    // The hit test answers with a character offset, and the edit takes one. A mismatch
    // here would tick a different line than the one under the cursor.
    let text = "- [ ] one\n- [ ] two"
    let view = editor(text)
    let location = try! #require(view.box(at: centreOfBox(view, 1)))
    let edit = try! #require(MarkdownEditing.toggledBox(in: text, at: location))
    let result = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    #expect(result == "- [ ] one\n- [x] two")
}

// MARK: - Keeping up with edits

/// Draws the text view a decoration overlay belongs to, exactly as the screen would.
@MainActor
private func snapshot(_ view: MarkdownDecorationView) -> NSBitmapImageRep {
    let textView = view.textView!
    textView.drawsBackground = true
    textView.backgroundColor = .white
    let bitmap = textView.bitmapImageRepForCachingDisplay(in: textView.bounds)!
    textView.cacheDisplay(in: textView.bounds, to: bitmap)
    return bitmap
}

@MainActor
@Test func decorationsFollowTheTextAfterAnEdit() {
    // Layout is lazy. Drawing straight after an edit used to measure the text as it was,
    // which put every checkbox and rule a line away from the marker it covers. Nothing
    // here calls `ensureLayout`, on purpose: the drawing has to do it.
    let view = editor("- [ ] one")
    let storage = view.textView!.textStorage!

    let firstLine = ink(in: snapshot(view), width: 320, x: 0...14, y: 0...20)
    #expect(firstLine > 0, "the box was not on the first line to begin with")

    // A line pushed in above it, which is what applying a block to another line does.
    storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "a heading\n")
    MarkdownStyler.apply(to: storage, baseFont: .systemFont(ofSize: 14))
    view.decorations = MarkdownStyler.decorations(in: storage.string)

    let after = snapshot(view)
    #expect(ink(in: after, width: 320, x: 0...14, y: 24...48) > 0,
            "the box did not move down to the line its marker is now on")
}

@MainActor
@Test func aRuleFollowsTheTextAfterAnEditToo() {
    let view = editor("---")
    let storage = view.textView!.textStorage!
    storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "a heading\n")
    MarkdownStyler.apply(to: storage, baseFont: .systemFont(ofSize: 14))
    view.decorations = MarkdownStyler.decorations(in: storage.string)

    let after = snapshot(view)
    // Wide ink on the second line, and none across the first, where the heading is.
    #expect(ink(in: after, width: 320, x: 200...300, y: 24...48) > 0)
    #expect(ink(in: after, width: 320, x: 200...300, y: 0...20) == 0)
}

@MainActor
@Test func clickingAboxAsksForThatBoxToBeToggled() {
    let view = editor("- [ ] one\n- [ ] two")
    var asked: [Int] = []
    view.toggle = { asked.append($0) }
    view.click(at: centreOfBox(view, 1))
    #expect(asked == [10])
}

@MainActor
@Test func clickingBesideABoxAsksForNothing() {
    let view = editor("- [ ] one")
    var asked: [Int] = []
    view.toggle = { asked.append($0) }
    view.click(at: NSPoint(x: 200, y: centreOfBox(view, 0).y))
    #expect(asked.isEmpty)
}

// MARK: - Clicking a link

/// The same offscreen editor, wired the way both apps wire it: the view asks what a
/// character links to and the answer comes from `MarkdownSyntax`.
@MainActor
private func linkEditor(_ text: String, width: CGFloat = 480) -> MarkdownDecorationView {
    let view = editor(text, width: width)
    view.links = MarkdownStyler.links(in: text)
    view.refreshTargets()
    return view
}

/// The middle of some text on screen.
@MainActor
private func middleOf(_ words: String, in view: MarkdownDecorationView) -> NSPoint {
    let text = view.textView!.string as NSString
    let area = view.rect(of: text.range(of: words))!
    return NSPoint(x: area.midX, y: area.midY)
}

@MainActor
@Test func clickingAnAddressFindsWhereItGoes() {
    let view = linkEditor("see https://example.com now")
    #expect(view.target(at: middleOf("example", in: view)) == URL(string: "https://example.com"))
}

@MainActor
@Test func clickingTheWordsBesideAnAddressFindsNothing() {
    let view = linkEditor("see https://example.com now")
    #expect(view.target(at: middleOf("see", in: view)) == nil)
}

/// The nearest character to a point is not the character at it. Without checking the
/// point against the character's own rectangle, clicking the empty half of a line that
/// ends in a link would open it.
@MainActor
@Test func clickingTheEmptySpaceAfterALineFindsNothing() {
    let view = linkEditor("see https://example.com")
    let end = middleOf("example.com", in: view)
    #expect(view.target(at: NSPoint(x: end.x + 200, y: end.y)) == nil)
}

@MainActor
@Test func clickingALabelFindsTheAddressItHides() {
    let view = linkEditor("See [the issue](https://example.com/312) today")
    #expect(view.target(at: middleOf("the issue", in: view))
        == URL(string: "https://example.com/312"))
}

@MainActor
@Test func aClickOnALinkIsFollowedRatherThanTicked() {
    let view = linkEditor("see https://example.com now")
    var followed: URL?
    var ticked: Int?
    view.follow = { followed = $0 }
    view.toggle = { ticked = $0 }
    view.click(at: middleOf("example", in: view))
    #expect(followed == URL(string: "https://example.com"))
    #expect(ticked == nil)
}

/// A checkbox still ticks now that a link shares the same click handler.
///
/// This does not prove the order the two are asked in, and it was written as though it
/// did. Swapping them fails nothing: a box is drawn over a hidden `- [ ]` marker and a
/// link is painted on visible words, and probing every point across such a line found no
/// point that is both. The order is arbitrary, and this guards the wiring rather than it.
@MainActor
@Test func aClickOnABoxIsStillTickedRatherThanFollowed() {
    let view = linkEditor("- [ ] see https://example.com")
    var followed: URL?
    var ticked: Int?
    view.follow = { followed = $0 }
    view.toggle = { ticked = $0 }
    view.click(at: centreOfBox(view, 0))
    #expect(ticked == 0)
    #expect(followed == nil)
}
