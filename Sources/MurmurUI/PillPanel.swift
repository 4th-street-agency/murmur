import AppKit
import SwiftUI

/// What the dictation controller needs from a pill.
///
/// A protocol rather than the concrete panel so the controller can be tested against a
/// spy. Without this every test had to pass `pill: nil`, which left the entire pill
/// surface unobserved, including the half of the privacy rule where a refused take's
/// words survive only on screen.
@MainActor
public protocol PillPresenting: AnyObject, Sendable {
    func show(_ state: PillState)
    func updateLevel(_ level: Float)
    func hide()
}

@MainActor
public final class PillPanel: PillPresenting {
    private let panel: NSPanel
    private let model = PillModel()
    private var resizeObserver: NSObjectProtocol?

    /// The screen the current showing is anchored to, captured once per `show()`.
    ///
    /// Re-picking the screen on every recentre would let the pill jump to another display
    /// mid-animation just because the pointer moved.
    private var anchor: NSRect?

    /// How far the pill floats above the bottom of the screen.
    private let bottomInset: CGFloat = 24

    public init(barCount: Int = 8) {
        model.buffer = WaveformBuffer(barCount: barCount)

        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let root = PillHost(model: model)
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = [.preferredContentSize]
        panel.contentView = hosting

        // The hosting view resizes the window to the pill's width on its own schedule, and
        // keeps doing it while the width animates between states. Recentring on every
        // resize is what keeps the pill on the screen's midline throughout, rather than
        // only at the instant `show()` happened to measure.
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.recentre() }
        }
    }

    // Isolated so it can touch the observer token, which is not `Sendable`.
    isolated deinit {
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
    }

    public func show(_ state: PillState) {
        model.state = state
        guard state != .hidden else { hide(); return }
        if state == .listening || state == .latched { model.buffer.reset() }
        anchor = targetScreen()?.visibleFrame
        recentre()
        panel.orderFrontRegardless()
    }

    public func updateLevel(_ level: Float) {
        model.buffer.push(level)
    }

    public func hide() {
        panel.orderOut(nil)
    }

    /// Bottom centre of the anchored screen, using the panel's own width.
    ///
    /// The width has to come from the panel's frame and nowhere else. `NSHostingView` with
    /// `.preferredContentSize` owns the window's size and updates it asynchronously, so any
    /// width computed here is stale before it is used. The previous version measured
    /// `contentView.fittingSize`, which returns 0 for this view in every state (its
    /// `intrinsicContentSize` is `noIntrinsicMetric`), so the guard against a zero
    /// measurement fell through to a 320pt fallback on every single call while the window
    /// itself really was pill-width. That mismatch is what put the pill ~108pt left of
    /// centre. Centring on `panel.frame.width` is correct whether or not the hosting view
    /// has resized the window yet, because the pill draws centred inside the window either
    /// way.
    private func recentre() {
        guard let frame = anchor ?? targetScreen()?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(
            x: (frame.midX - panel.frame.width / 2).rounded(),
            y: frame.minY + bottomInset
        ))
    }

    // Test seam. The centring bug was invisible to tests because nothing could observe
    // where the panel actually landed after the hosting view resized it.
    var testFrame: NSRect { panel.frame }
    var testAnchor: NSRect? { anchor }
    /// Drive the resize `NSHostingView` performs when it adopts the pill's real width.
    func testResizeContent(toWidth width: CGFloat) {
        panel.setContentSize(NSSize(width: width, height: 33))
    }

    private func targetScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }

}

@MainActor
final class PillModel: ObservableObject {
    @Published var state: PillState = .hidden
    @Published var buffer = WaveformBuffer()
}

private struct PillHost: View {
    @ObservedObject var model: PillModel

    var body: some View {
        PillView(
            state: model.state,
            bars: model.buffer.bars,
            onCopy: { text in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        )
        .fixedSize()
    }
}
