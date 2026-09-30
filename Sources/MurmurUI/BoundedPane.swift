import SwiftUI

/// Content that cannot make the view around it any taller.
///
/// `frame(maxHeight: .infinity)` reads like a limit and is not one. It only grows a view
/// that would otherwise be smaller; a child that demands more still gets more, and the
/// demand travels all the way up. That is how the note screen went blank: the summary tab
/// asked for 1549 points inside a 445 point pane, the pane reported 1764 inside a 660 point
/// window, and the title, the tabs and the sidebar were pushed off the top of the screen.
/// Which view asked for 1549 was never established. Three guesses at it were each wrong
/// when measured, which is why this is a bound rather than a fourth guess.
///
/// A `GeometryReader` accepts whatever size it is offered and never asks for more, and it
/// offers that size on to what is inside it. So the wrapper looks like it does nothing and
/// does the one thing needed: a demand raised in here stops here. Anything placed inside
/// should fill the space it is offered, and should scroll if it can overflow, because
/// content taller than the bound is now clipped instead of escaping.
///
/// The obvious extra of handing the size down as an exact `frame` was tried and measured:
/// a fixed frame boxes the content and aligns it, it does not stretch it, so it changed
/// nothing here. Deleting this wrapper, on the other hand, fails `BoundedPaneTests`.
public struct Bounded<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        // The size is deliberately unused. Reading it is not the point; being a view that
        // never asks for more than it is given is.
        GeometryReader { _ in content }
    }
}
