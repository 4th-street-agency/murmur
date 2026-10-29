import SwiftUI
import Testing

@testable import MurmurUI

/// Where a line of chips breaks.
@Suite struct FlowRowsTests {
    private func chips(_ widths: [CGFloat], height: CGFloat = 20) -> [CGSize] {
        widths.map { CGSize(width: $0, height: height) }
    }

    @Test func everythingOnOneLineWhenItFits() {
        let rows = FlowRows.rows(of: chips([40, 40, 40]), within: 200, spacing: 8)
        #expect(rows.count == 1)
        #expect(rows[0].indices == [0, 1, 2])
        // Two gaps between three chips, not three.
        let expected: CGFloat = 40 + 8 + 40 + 8 + 40
        #expect(rows[0].width == expected)
    }

    @Test func whatDoesNotFitGoesToTheNextLine() {
        let rows = FlowRows.rows(of: chips([40, 40, 40]), within: 100, spacing: 8)
        #expect(rows.map(\.indices) == [[0, 1], [2]])
    }

    /// The spacing counts against the width. Two 47 wide chips fit in 100 on their own and
    /// do not once the gap between them is paid for, and forgetting that is how a row ends
    /// up wider than it was given and squashed anyway.
    ///
    /// 47 and not 46: at 46 the pair comes to exactly 100, which fits, and the test would
    /// have passed whether or not the gap was counted.
    @Test func theGapBetweenItemsIsPaidForOutOfTheWidth() {
        #expect(FlowRows.rows(of: chips([47, 47]), within: 100, spacing: 0).count == 1)
        #expect(FlowRows.rows(of: chips([47, 47]), within: 100, spacing: 8).count == 2)
    }

    /// Nothing is dropped and nothing is shrunk. An item too wide for any line still gets
    /// one, because overhanging is better than vanishing, and better than the squashing
    /// this exists to stop.
    @Test func anItemWiderThanTheLineKeepsItsWidth() {
        let rows = FlowRows.rows(of: chips([300]), within: 100, spacing: 8)
        #expect(rows.count == 1)
        #expect(rows[0].width == 300)
    }

    @Test func aLineIsAsTallAsItsTallestItem() {
        let sizes = [CGSize(width: 40, height: 20), CGSize(width: 40, height: 34)]
        let rows = FlowRows.rows(of: sizes, within: 200, spacing: 8)
        #expect(rows[0].height == 34)
    }

    @Test func nothingAtAllIsNoRows() {
        #expect(FlowRows.rows(of: [], within: 200, spacing: 8).isEmpty)
    }

    // MARK: height

    @Test func heightAddsTheLinesAndTheGapsBetweenThem() {
        let rows = FlowRows.rows(of: chips([40, 40, 40]), within: 100, spacing: 8)
        let expected: CGFloat = 20 + 6 + 20
        #expect(FlowRows.height(of: rows, lineSpacing: 6) == expected)
    }

    @Test func oneLineHasNoGapUnderIt() {
        let rows = FlowRows.rows(of: chips([40]), within: 100, spacing: 8)
        #expect(FlowRows.height(of: rows, lineSpacing: 6) == 20)
    }

    @Test func nothingIsNoHeight() {
        #expect(FlowRows.height(of: [], lineSpacing: 6) == 0)
    }
}

#if os(macOS)
import AppKit

/// What the layout does once SwiftUI has it, rather than what the arithmetic says.
@MainActor
@Suite struct FlowLayoutTests {
    private struct Chip: View {
        let text: String
        var body: some View {
            Text(text)
                .font(.system(size: 11))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
        }
    }

    private func height(ofChips texts: [String], width: CGFloat) -> CGFloat {
        let view = FlowLayout(spacing: 8, lineSpacing: 6) {
            ForEach(texts, id: \.self) { Chip(text: $0) }
        }
        .frame(width: width)
        return NSHostingView(rootView: view).fittingSize.height
    }

    private let tags = ["#sdgds", "#google-ads", "#meeting"]

    /// The defect, measured. A narrow row used to stay one line tall and squeeze its chips
    /// until the words broke apart; now it takes a second line and the chips keep their
    /// width. Height is how that shows up from outside.
    @Test func aNarrowRowGetsTallerRatherThanThinner() {
        let wide = height(ofChips: tags, width: 400)
        let narrow = height(ofChips: tags, width: 120)
        #expect(narrow > wide, "a narrow row must wrap, not compress")
    }

    @Test func aWideRowStaysOnOneLine() {
        let wide = height(ofChips: tags, width: 400)
        let wider = height(ofChips: tags, width: 900)
        #expect(wide == wider)
    }
}
#endif
