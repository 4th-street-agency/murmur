import AppKit
import Testing
@testable import MurmurUI

/// The pill sits on the screen's midline whatever width it ends up being.
///
/// `NSHostingView` owns the panel's width and adopts the pill's real width asynchronously,
/// after `show()` has returned. Centring therefore has to survive a resize that arrives
/// later, which is precisely what the shipped version did not do: it centred a 320pt
/// fallback while the window was really ~104pt wide, putting the pill ~108pt left of
/// centre on screen.
@MainActor
struct PillPanelTests {
    /// Let the main-queue notification observer run.
    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
    }

    @Test func thePillIsCentredAfterTheHostingViewAdoptsItsRealWidth() {
        let pill = PillPanel()
        pill.show(.settled(text: "hello there"))
        let anchor = try! #require(pill.testAnchor)

        pill.testResizeContent(toWidth: 104)
        settle()

        #expect(abs(pill.testFrame.midX - anchor.midX) <= 1,
                "pill centre \(pill.testFrame.midX) should be on the screen midline \(anchor.midX)")
    }

    @Test func itStaysCentredAcrossEveryWidthTheAnimationPassesThrough() {
        let pill = PillPanel()
        pill.show(.listening)
        let anchor = try! #require(pill.testAnchor)

        // The width animates between states rather than jumping, so it is off-centre at
        // every intermediate width unless each resize recentres.
        for width in stride(from: 104.0, through: 200.0, by: 8.0) {
            pill.testResizeContent(toWidth: width)
            settle()
            #expect(abs(pill.testFrame.midX - anchor.midX) <= 1,
                    "off-centre at width \(width): midX \(pill.testFrame.midX) vs \(anchor.midX)")
        }
    }

    @Test func theAnchorDoesNotFollowThePointerBetweenShows() {
        let pill = PillPanel()
        pill.show(.listening)
        let first = try! #require(pill.testAnchor)
        pill.testResizeContent(toWidth: 104)
        settle()
        #expect(pill.testAnchor == first, "the anchor must be captured per show, not per resize")
    }
}
