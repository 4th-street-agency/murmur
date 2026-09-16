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
    }

    public func show(_ state: PillState) {
        model.state = state
        guard state != .hidden else { hide(); return }
        if state == .listening || state == .latched { model.buffer.reset() }
        reposition()
        panel.orderFrontRegardless()
    }

    public func updateLevel(_ level: Float) {
        model.buffer.push(level)
    }

    public func hide() {
        panel.orderOut(nil)
    }

    /// Bottom centre of whichever screen holds the mouse, 80pt above the bottom edge.
    private func reposition() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.layoutIfNeeded()
        // A zero fittingSize is the real hazard, not a nil contentView. SwiftUI may not have
        // laid out on the very first `show()`, and sizing the panel to zero makes it invisible
        // with no error anywhere.
        let measured = panel.contentView?.fittingSize ?? .zero
        let size = (measured.width > 1 && measured.height > 1)
            ? measured
            : NSSize(width: 320, height: 44)
        panel.setContentSize(size)
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - size.width / 2,
            y: frame.minY + 80
        ))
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
