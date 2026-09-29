import Foundation
import Testing
@testable import MarkdownKit

private func pressingReturn(_ text: String, at caret: Int) -> String? {
    guard let edit = ListContinuation.returnPressed(in: text, caret: caret) else { return nil }
    return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
}

// MARK: - Carrying the marker down

@Test func returnOnABulletStartsAnotherBullet() {
    #expect(pressingReturn("- first", at: 7) == "- first\n- ")
}

@Test func returnOnAnAsteriskBulletKeepsTheAsterisk() {
    #expect(pressingReturn("* first", at: 7) == "* first\n* ")
}

@Test func returnOnAQuoteCarriesTheQuote() {
    #expect(pressingReturn("> a point", at: 9) == "> a point\n> ")
}

@Test func returnOnATodoStartsAnotherUntickedOne() {
    #expect(pressingReturn("- [ ] a task", at: 12) == "- [ ] a task\n- [ ] ")
}

@Test func returnOnAFinishedTodoDoesNotCarryTheTickDown() {
    // Carrying it would mark work done that nobody has done.
    #expect(pressingReturn("- [x] done", at: 10) == "- [x] done\n- [ ] ")
    #expect(pressingReturn("- [X] done", at: 10) == "- [X] done\n- [ ] ")
}

@Test func aNumberedListCountsOn() {
    #expect(pressingReturn("1. first", at: 8) == "1. first\n2. ")
    #expect(pressingReturn("9. ninth", at: 8) == "9. ninth\n10. ")
}

@Test func indentationIsKeptSoANestedListStaysNested() {
    #expect(pressingReturn("  - nested", at: 10) == "  - nested\n  - ")
}

@Test func returnInTheMiddleOfAnItemSplitsItAndCarriesTheMarker() {
    #expect(pressingReturn("- first and second", at: 9) == "- first a\n- nd second")
}

@Test func theMarkerIsCarriedFromTheLineTheCaretIsOnNotTheFirstOne() {
    let text = "- one\n- two\nplain"
    #expect(pressingReturn(text, at: 11) == "- one\n- two\n- \nplain")
}

// MARK: - Leaving the list

@Test func returnOnAnEmptyItemTakesTheMarkerOff() {
    // The second press. The line is left empty rather than gaining another bullet.
    #expect(pressingReturn("- first\n- ", at: 10) == "- first\n")
}

@Test func leavingAnEmptyTodoTakesTheWholeMarker() {
    #expect(pressingReturn("- [ ] ", at: 6) == "")
}

@Test func leavingAnEmptyNestedItemTakesTheIndentTooSoTheCaretComesBackToTheMargin() {
    #expect(pressingReturn("  - ", at: 4) == "")
}

@Test func anItemHoldingOnlySpacesCountsAsEmpty() {
    #expect(pressingReturn("-   ", at: 4) == "")
}

@Test func theCaretEndsWhereTheMarkerWas() {
    let edit = ListContinuation.returnPressed(in: "- one\n- ", caret: 8)
    #expect(edit?.caret == 6)
}

// MARK: - Lines that are not lists

@Test func returnOnOrdinaryTextIsLeftAlone() {
    #expect(pressingReturn("just a sentence", at: 15) == nil)
}

@Test func returnOnAHeadingDoesNotMakeAnotherHeading() {
    // The line after a heading is the paragraph under it.
    #expect(pressingReturn("# Title", at: 7) == nil)
    #expect(pressingReturn("## Section", at: 10) == nil)
}

@Test func aDashWithNoSpaceIsNotAList() {
    #expect(pressingReturn("-no space", at: 9) == nil)
}

@Test func aDividerIsNotAList() {
    #expect(pressingReturn("---", at: 3) == nil)
}

@Test func anEmptyNoteIsLeftAlone() {
    #expect(pressingReturn("", at: 0) == nil)
}

@Test func aCaretPastTheEndIsRefused() {
    #expect(ListContinuation.returnPressed(in: "- one", caret: 99) == nil)
}

// MARK: - The whole gesture

@Test func twoPressesLeaveTheListAndTheFirstOneDidNot() {
    // The behaviour as described: Return continues, Return again ends it.
    var text = "- first"
    text = pressingReturn(text, at: (text as NSString).length)!
    #expect(text == "- first\n- ")
    text = pressingReturn(text, at: (text as NSString).length)!
    #expect(text == "- first\n")
}

@Test func whatIsCarriedDownIsReadBackAsTheSameKindOfLine() {
    // The continuation and the styler have to agree, or Return produces a marker the
    // editor does not draw.
    for start in ["- one", "* one", "> one", "- [ ] one", "1. one"] {
        let after = pressingReturn(start, at: (start as NSString).length)!
        let newLine = after.split(separator: "\n", omittingEmptySubsequences: false).last!
        #expect(ListContinuation.item(of: String(newLine)) != nil,
                "\(start) carried down something that is not a list line")
    }
}

// MARK: - Indenting

private func indenting(_ text: String, at caret: Int, outward: Bool = false) -> String? {
    guard let edit = ListContinuation.indent(in: text, caret: caret, outward: outward)
    else { return nil }
    return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
}

@Test func tabIndentsAListItem() {
    #expect(indenting("- a point", at: 9) == "  - a point")
}

@Test func tabIndentsAgainFromAnAlreadyIndentedItem() {
    #expect(indenting("  - a point", at: 11) == "    - a point")
}

@Test func shiftTabTakesALevelBack() {
    #expect(indenting("  - a point", at: 11, outward: true) == "- a point")
}

@Test func shiftTabOnAnUnindentedItemIsRefused() {
    // Refused rather than doing nothing, so Shift-Tab still does whatever it otherwise
    // would rather than being swallowed.
    #expect(indenting("- a point", at: 9, outward: true) == nil)
}

@Test func tabInAParagraphIsNotAnIndent() {
    // Taking the Tab key away from prose to do something nobody asked for.
    #expect(indenting("just a sentence", at: 15) == nil)
    #expect(indenting("# A heading", at: 11) == nil)
}

@Test func everyKindOfListItemIndents() {
    for line in ["- a", "* a", "> a", "- [ ] a", "1. a"] {
        #expect(indenting(line, at: (line as NSString).length) == "  " + line, "\(line)")
    }
}

@Test func indentingMovesTheCaretWithTheText() {
    let edit = ListContinuation.indent(in: "- a point", caret: 9)
    #expect(edit?.caret == 11)
}

@Test func outdentingDoesNotPullTheCaretBeforeTheLine() {
    // Caret at the very start of an indented line: taking two characters off it must not
    // send the caret onto the line above.
    let edit = ListContinuation.indent(in: "  - a", caret: 0, outward: true)
    #expect(edit?.caret == 0)
}

@Test func anIndentedItemStillContinuesAtItsOwnLevel() {
    // The two features have to agree, or Tab then Return loses the nesting.
    let indented = indenting("- a point", at: 9)!
    let caret = (indented as NSString).length
    let edit = ListContinuation.returnPressed(in: indented, caret: caret)!
    let after = (indented as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    #expect(after == "  - a point\n  - ")
}
