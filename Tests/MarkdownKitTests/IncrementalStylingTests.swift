#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Foundation
import Testing
@testable import MarkdownKit

// Everything here builds and mutates `NSTextStorage` and asks AppKit for fonts. Those are
// main-thread objects, and the tests run in parallel with others that drive AppKit on the
// main actor, which made this file fail about one run in ten with a range that carried no
// attributes at all. Pinning it to the main actor is the fix; the styler itself is pure.
@MainActor
private var font: PlatformFont { .systemFont(ofSize: 14) }

/// Every attribute in the storage, as one comparable value.
@MainActor
private func attributes(of storage: NSTextStorage) -> [String] {
    var out: [String] = []
    let full = NSRange(location: 0, length: storage.length)
    storage.enumerateAttributes(in: full) { values, range, _ in
        let font = (values[.font] as? PlatformFont).map { "\($0.pointSize)/\($0.fontName)" } ?? "-"
        let colour = (values[.foregroundColor] as? PlatformColor)?.description ?? "-"
        let strike = (values[.strikethroughStyle] as? Int).map(String.init) ?? "-"
        out.append("\(range.location)+\(range.length) \(font) \(colour) \(strike)")
    }
    return out
}

/// Types `insert` at `caret`, styling only what changed, and returns the result beside a
/// storage styled from scratch. They have to agree.
@MainActor
private func typed(into text: String, _ insert: String, at caret: Int) -> (incremental: [String], whole: [String]) {
    let incremental = NSTextStorage(string: text)
    MarkdownStyler.apply(to: incremental, baseFont: font)
    incremental.replaceCharacters(in: NSRange(location: caret, length: 0), with: insert)
    MarkdownStyler.apply(
        to: incremental, baseFont: font,
        edited: NSRange(location: caret, length: (insert as NSString).length))

    let whole = NSTextStorage(string: incremental.string)
    MarkdownStyler.apply(to: whole, baseFont: font)
    return (attributes(of: incremental), attributes(of: whole))
}

@MainActor
@Test func typingALetterStylesTheSameAsStylingEverything() {
    let result = typed(into: "# Title\nsome words\n- [ ] a task", "x", at: 12)
    #expect(result.incremental == result.whole)
}

@MainActor
@Test func typingTheSpaceThatMakesAHeadingRestylesTheLine() {
    // "#Title" is not a heading; "# Title" is. The space is one character and it changes
    // the whole line, which is the case a naive "restyle one character" would miss.
    let result = typed(into: "#Title\nbody", " ", at: 1)
    #expect(result.incremental == result.whole)
}

@MainActor
@Test func pressingReturnDoesNotHandTheHeadingsFontToTheNewLine() {
    // The split inherits attributes, so the line below a heading would come out huge.
    let result = typed(into: "# Title", "\n", at: 7)
    #expect(result.incremental == result.whole)
}

@MainActor
@Test func pressingReturnInsideALineStylesBothHalves() {
    let result = typed(into: "# Title and more", "\n", at: 8)
    #expect(result.incremental == result.whole)
}

@MainActor
@Test func typingTheLastBracketOfATodoHidesTheWholeMarker() {
    let result = typed(into: "- [ ] a task", "x", at: 3)
    #expect(result.incremental == result.whole)
}

@MainActor
@Test func typingAtTheVeryStartOfTheNoteIsStyledToo() {
    let result = typed(into: "Title\nbody", "#", at: 0)
    #expect(result.incremental == result.whole)
}

@MainActor
@Test func typingAtTheVeryEndOfTheNoteIsStyledToo() {
    let result = typed(into: "# Title\nbod", "y", at: 11)
    #expect(result.incremental == result.whole)
}

@MainActor
@Test func theThirdDashThatMakesADividerRestylesTheLine() {
    let result = typed(into: "--\nbelow", "-", at: 2)
    #expect(result.incremental == result.whole)
}

@MainActor
@Test func typingIntoAnEmptyNoteIsStyled() {
    let result = typed(into: "", "#", at: 0)
    #expect(result.incremental == result.whole)
}

@MainActor
@Test func everyCaretPositionInANoteStylesTheSameEitherWay() {
    // The property, everywhere, rather than at the handful of places I thought of.
    let text = "# Title\n- [ ] a task\n> quoted\n---\nplain **bold** words"
    for caret in 0...(text as NSString).length {
        let result = typed(into: text, "z", at: caret)
        #expect(result.incremental == result.whole, "typing at \(caret) styled differently")
    }
}

@MainActor
@Test func deletingACharacterStylesTheSameAsStylingEverything() {
    let text = "# Title\n- [ ] a task\n---\nwords"
    for caret in 1...(text as NSString).length {
        let storage = NSTextStorage(string: text)
        MarkdownStyler.apply(to: storage, baseFont: font)
        storage.replaceCharacters(in: NSRange(location: caret - 1, length: 1), with: "")
        MarkdownStyler.apply(
            to: storage, baseFont: font, edited: NSRange(location: caret - 1, length: 0))

        let whole = NSTextStorage(string: storage.string)
        MarkdownStyler.apply(to: whole, baseFont: font)
        #expect(attributes(of: storage) == attributes(of: whole),
                "deleting before \(caret) styled differently")
    }
}

@MainActor
@Test func aKeystrokeInALongNoteIsStyledInWellUnderAFrame() {
    // The measurement this was built for. Styling the whole note on every keystroke cost
    // 37ms in a note this size, against a 16ms frame, so typing into a long meeting note
    // stuttered. The budget is far above what it now measures (0.03ms) and far below the
    // 37ms a return to whole-document styling would cost, so it catches the regression
    // without failing on a busy machine.
    var lines: [String] = []
    for i in 0..<2000 {
        lines.append(i % 3 == 0 ? "## Section \(i)" : "Some prose with **bold**, line \(i).")
    }
    let text = lines.joined(separator: "\n")
    let storage = NSTextStorage(string: text)
    MarkdownStyler.apply(to: storage, baseFont: font)

    let caret = (text as NSString).length / 2
    var best = Double.greatestFiniteMagnitude
    for _ in 0..<5 {
        let start = DispatchTime.now().uptimeNanoseconds
        MarkdownStyler.apply(
            to: storage, baseFont: font, edited: NSRange(location: caret, length: 1))
        best = min(best, Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
    }
    #expect(best < 5, "one keystroke took \(String(format: "%.2f", best))ms")
}

@MainActor
@Test func theDecorationsOfALongNoteAreWorkedOutInWellUnderAFrame() {
    // This one cannot be incremental: every offset after an edit has moved, so the whole
    // note is read on every keystroke. It has to stay cheap.
    var lines: [String] = []
    for i in 0..<2000 {
        lines.append(i % 4 == 0 ? "- [ ] task \(i)" : "Some prose, line \(i).")
    }
    let text = lines.joined(separator: "\n")

    _ = MarkdownStyler.decorations(in: text)
    var best = Double.greatestFiniteMagnitude
    for _ in 0..<5 {
        let start = DispatchTime.now().uptimeNanoseconds
        _ = MarkdownStyler.decorations(in: text)
        best = min(best, Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
    }
    #expect(best < 12, "the decorations took \(String(format: "%.2f", best))ms")
}

// MARK: - Restyling the line that was actually typed on

/// Types text one character at a time the way the editor's delegate does: work out the
/// edited range from the caret and the length, then restyle around it.
@MainActor
private func typing(_ typed: String, into text: String, at start: Int) -> NSTextStorage {
    let storage = NSTextStorage(string: text)
    MarkdownStyler.apply(to: storage, baseFont: font)
    var caret = start
    var before = storage.length
    for character in typed {
        storage.replaceCharacters(in: NSRange(location: caret, length: 0), with: String(character))
        caret += 1
        let edited = MarkdownEditing.edited(
            caret: caret, lengthBefore: before, lengthAfter: storage.length)
        before = storage.length
        MarkdownStyler.apply(to: storage, baseFont: font, edited: edited)
    }
    return storage
}

@MainActor
private func size(_ storage: NSTextStorage, of word: String) -> CGFloat {
    let at = (storage.string as NSString).range(of: word)
    guard at.location != NSNotFound else { return 0 }
    return (storage.attribute(.font, at: at.location, effectiveRange: nil) as? PlatformFont)?
        .pointSize ?? 0
}

@MainActor
@Test func typingAHeadingMarkerMakesTheLineAHeading() {
    // The regression this was written for: the edited range was read from the storage,
    // which reports `NSNotFound` by then, so every keystroke restyled the end of the note
    // and never the line being typed on. Typing "# " in front of a word did nothing at all
    // until the note was closed and opened again.
    let storage = typing("# ", into: "Questions\nbody text", at: 0)
    #expect(size(storage, of: "Questions") == 26)
}

@MainActor
@Test func typingTheSecondHashDeepensTheHeading() {
    let storage = typing("#", into: "# Questions\nbody", at: 1)
    #expect(size(storage, of: "Questions") == 20)
}

@MainActor
@Test func typingALineFurtherDownStylesThatLineAndNotAnother() {
    let storage = typing("# ", into: "first\nsecond\nthird", at: 6)
    #expect(size(storage, of: "second") == 26)
    #expect(size(storage, of: "first") == 14)
    #expect(size(storage, of: "third") == 14)
}

@MainActor
@Test func typingAWholeHeadingFromEmptyWorks() {
    let storage = typing("# Title", into: "", at: 0)
    #expect(size(storage, of: "Title") == 26)
}

@MainActor
@Test func pastingSeveralCharactersAtOnceStylesTheLine() {
    // One edit of many characters, which is what a paste is.
    let storage = NSTextStorage(string: "Questions\nbody")
    MarkdownStyler.apply(to: storage, baseFont: font)
    let before = storage.length
    storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "## ")
    MarkdownStyler.apply(to: storage, baseFont: font, edited: MarkdownEditing.edited(
        caret: 3, lengthBefore: before, lengthAfter: storage.length))
    #expect(size(storage, of: "Questions") == 20)
}

@MainActor
@Test func deletingTheMarkerTakesTheHeadingBackOff() {
    let storage = NSTextStorage(string: "# Questions\nbody")
    MarkdownStyler.apply(to: storage, baseFont: font)
    let before = storage.length
    storage.replaceCharacters(in: NSRange(location: 0, length: 2), with: "")
    MarkdownStyler.apply(to: storage, baseFont: font, edited: MarkdownEditing.edited(
        caret: 0, lengthBefore: before, lengthAfter: storage.length))
    #expect(size(storage, of: "Questions") == 14)
}

@Test func anEditedRangeCoversWhatWasInserted() {
    #expect(MarkdownEditing.edited(caret: 3, lengthBefore: 5, lengthAfter: 8)
        == NSRange(location: 0, length: 3))
}

@Test func anEditedRangeForADeletionSitsAtTheCaret() {
    #expect(MarkdownEditing.edited(caret: 4, lengthBefore: 9, lengthAfter: 5)
        == NSRange(location: 4, length: 0))
}

@Test func anEditedRangeNeverReachesPastTheText() {
    // Every caller passes this straight to `NSString`, which traps on an out of bounds
    // range rather than returning nothing.
    let edited = MarkdownEditing.edited(caret: 99, lengthBefore: 0, lengthAfter: 4)
    #expect(edited.location + edited.length <= 4)
    #expect(edited.location >= 0)
}
