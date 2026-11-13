import AppKit
import CalendarKit
import SwiftUI

/// The meeting reminder, on screen rather than in Notification Centre.
///
/// A notification is read and dismissed in the same motion, and the thing worth doing,
/// joining the call with notes already running, is two taps behind a banner that has
/// usually gone. This grows out of the bottom of the screen where the dictation pill
/// appears, stays until it is answered, and carries the one action that matters.
@MainActor
final class MeetingReminderPanel {
    private let panel: NSPanel
    private let model = ReminderModel()

    /// Matches the pill, so the two come from the same place on screen.
    private let bottomInset: CGFloat = 24
    /// Roomier than the card. A shadow is drawn inside the window, so a window sized to
    /// the card clips it into a hard-edged rectangle, which is the "box" around it.
    private let size = NSSize(width: 480, height: 190)

    init() {
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The card draws its own shadow, inside a window that has to stay transparent
        // while the card slides up through it.
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let hosting = NSHostingView(rootView: ReminderCardHost(model: model))
        panel.contentView = hosting
    }

    /// Shows the card for a meeting. Calling again with a different meeting replaces it.
    func show(_ meeting: Meeting, join: @escaping (Meeting) -> Void) {
        model.meeting = meeting
        model.join = { [weak self] in
            join(meeting)
            self?.hide()
        }
        model.dismiss = { [weak self] in self?.hide() }

        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = screen.visibleFrame
        panel.setFrame(
            NSRect(
                x: frame.midX - size.width / 2,
                y: frame.minY + bottomInset,
                width: size.width,
                height: size.height),
            display: false)
        panel.orderFrontRegardless()

        // The rise happens inside the window rather than by moving it. Animating an
        // NSWindow's frame fights the compositor and arrives in steps; animating a
        // SwiftUI offset inside a transparent window of fixed size is smooth, and lets
        // the card scale as it comes up.
        model.presented = false
        withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
            model.presented = true
        }
    }

    func hide() {
        withAnimation(.easeIn(duration: 0.18)) { model.presented = false }
        // Ordered out after the slide, or the card would vanish rather than leave.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            if model.presented == false { panel.orderOut(nil) }
        }
    }

    var isShowing: Bool { panel.isVisible }
}

@MainActor
private final class ReminderModel: ObservableObject {
    @Published var meeting: Meeting?
    @Published var presented = false
    var join: () -> Void = {}
    var dismiss: () -> Void = {}
}

private struct ReminderCardHost: View {
    @ObservedObject var model: ReminderModel
    /// Fades in place with Reduce Motion on, rather than rising and growing.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            if let meeting = model.meeting {
                ReminderCard(meeting: meeting, join: model.join, dismiss: model.dismiss)
                    .opacity(model.presented ? 1 : 0)
                    // Grows: it starts short and low, and rises into place.
                    .scaleEffect(model.presented || reduceMotion ? 1 : 0.86, anchor: .bottom)
                    .offset(y: model.presented || reduceMotion ? 0 : 40)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

private struct ReminderCard: View {
    let meeting: Meeting
    let join: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(meeting.title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Countdown(startsAt: meeting.startsAt)
            }
            Spacer(minLength: 8)

            VStack(spacing: 6) {
                Button(action: join) {
                    Text(meeting.joinURL == nil ? "Open meeting" : "Join")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(Color.primary))
                }
                .buttonStyle(.plain)

                Button("Not now", action: dismiss)
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: 400)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.quaternary, lineWidth: 1))
                // Softer and tighter than before, and now with room around it: the old
                // shadow was cut off by the window edge, which read as a grey rectangle
                // behind the card rather than as a shadow under it.
                .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        )
        .padding(.bottom, 10)
    }
}

/// Counts down on its own, so nothing has to tick it.
private struct Countdown: View {
    let startsAt: Date

    var body: some View {
        if startsAt <= Date() {
            Text("Starting now")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.orange)
        } else {
            HStack(spacing: 4) {
                Text("Starts in")
                Text(timerInterval: Date()...startsAt, countsDown: true)
                    .monospacedDigit()
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
    }
}
