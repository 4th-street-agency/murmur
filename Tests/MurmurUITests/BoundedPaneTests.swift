#if os(macOS)
import AppKit
import SwiftUI
import Testing

@testable import MurmurUI

/// What a pane demands of the window it is in.
///
/// The same shape as the note screen: a strip of chrome, then the content filling what is
/// left. `fittingSize` is the height the pane asks for, which is the quantity that went
/// wrong in the real window: a pane asking for 1764 points inside a 660 point window shows
/// its top corner and nothing else.
@MainActor private func demandedHeight(around content: some View) -> CGFloat {
    let pane = VStack(alignment: .leading, spacing: 0) {
        Color.clear.frame(height: 45)  // the tab bar, measured at 45 in the real window
        content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .frame(width: 771)  // the real pane's width
    return NSHostingView(rootView: pane).fittingSize.height
}

/// Records what a view was actually laid out at.
@MainActor private final class SizeBox { var size = CGSize(width: -1, height: -1) }

@MainActor
@Suite struct BoundedPaneTests {
    /// The other half of the bargain: nothing is starved.
    ///
    /// A bound that squeezed its content would be a worse bug than the one it fixes, since
    /// the tab filling this pane is a text editor and a note is not 20 points tall. Content
    /// that offers to fill gets the whole space, exactly.
    @Test func contentThatFillsGetsTheWholeSpace() {
        let box = SizeBox()
        let host = NSHostingView(rootView: Bounded {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { box.size = $0 }
        })
        host.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
        host.layoutSubtreeIfNeeded()
        #expect(box.size == CGSize(width: 400, height: 600))
    }

    /// The bug, stated as a measurement: a tall child drags the whole pane up with it.
    @Test func aTallChildStretchesAnUnboundedPane() {
        let height = demandedHeight(around: Color.clear.frame(height: 1549))
        #expect(height > 1500)
    }

    /// And the fix: the same child, inside the bound, asks nothing of the window.
    @Test func theSameChildInsideTheBoundDoesNot() {
        let height = demandedHeight(around: Bounded { Color.clear.frame(height: 1549) })
        #expect(height < 200)
    }

    /// Whatever the child wants, the answer is the same. A bound that merely happened to be
    /// larger than one test's number would pass the test above and still go blank on a
    /// longer note.
    @Test(arguments: [200.0, 1549.0, 12_000.0])
    func theBoundDoesNotDependOnHowMuchTheChildWants(_ wanted: CGFloat) {
        let height = demandedHeight(around: Bounded { Color.clear.frame(height: wanted) })
        #expect(height < 200)
    }

    /// Short content is not stretched by being bounded, so a pane that fits still fits.
    @Test func contentThatFitsIsUnaffected() {
        let height = demandedHeight(around: Bounded { Color.clear.frame(height: 40) })
        #expect(height < 200)
    }
}
#endif
