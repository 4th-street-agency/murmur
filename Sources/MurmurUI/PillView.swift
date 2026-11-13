import SwiftUI

public struct PillView: View {
    let state: PillState
    let bars: [Float]

    // Geometry. The inset is derived, not chosen: a capsule's end cap is a semicircle of
    // radius height/2, so a circular control is concentric with it only when inset by
    // capsuleRadius - controlRadius. At 12pt the button centre sat 3pt inside the cap
    // centre, which read as a larger gap at the corners than above and below.
    /// Everything below is derived from this, so the concentric nesting survives a resize.
    /// Hand-tuning the numbers individually is how the inset drifted off the cap centre
    /// the first time.
    private let scale: CGFloat = 0.75

    private var height: CGFloat { 44 * scale }
    private var control: CGFloat { 26 * scale }
    private var capsuleRadius: CGFloat { height / 2 }
    private var inset: CGFloat { capsuleRadius - control / 2 }
    private var gap: CGFloat { 10 * scale }
    private var dotSize: CGFloat { 9 * scale }
    private var textSize: CGFloat { 15 * scale }
    private var glyphSize: CGFloat { 12 * scale }
    /// How far the halo grows. Kept inside `control` so it never touches the pill edge.
    private let pulseScale: CGFloat = 2.4
    private let pulseOpacity: CGFloat = 0.45

    /// Drives the capture dot's pulse. Set once when capture starts and left alone;
    /// `repeatForever` does the rest.
    @State private var pulsing = false
    /// With Reduce Motion on, the halo does not run. The solid red dot says the same thing
    /// without something moving forever at the edge of the user's eye.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onCancel: () -> Void
    let onCommit: () -> Void
    let onCopy: (String) -> Void

    public init(
        state: PillState,
        bars: [Float],
        onCancel: @escaping () -> Void = {},
        onCommit: @escaping () -> Void = {},
        onCopy: @escaping (String) -> Void = { _ in }
    ) {
        self.state = state
        self.bars = bars
        self.onCancel = onCancel
        self.onCommit = onCommit
        self.onCopy = onCopy
    }

    public var body: some View {
        HStack(spacing: gap) {
            leading.frame(width: control, height: control)
            content
            if trailingExists { trailing.frame(width: control, height: control) }
        }
        .padding(.horizontal, inset)
        .frame(height: height)
        .background(Capsule().fill(Color(red: 0.06, green: 0.06, blue: 0.06)))
        .overlay(Capsule().strokeBorder(Color(white: 0.16), lineWidth: 1))
        // The pill's width changes on every state change, and it morphs rather than jumping.
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: state)
    }

    private var trailingExists: Bool { state.showsLatchControls || state.copyableText != nil }

    @ViewBuilder private var leading: some View {
        if state.showsLatchControls {
            button("xmark", "Cancel dictation", Color(white: 0.23), .white, action: onCancel)
        } else {
            statusDot
        }
    }

    /// The status dot, and while capturing, a halo growing out of it.
    ///
    /// The halo is a second circle in the same red at low opacity that scales up and fades
    /// as it goes, so the pill reads as live at a glance without anything moving in the
    /// pill's own layout. It sits behind the dot in a fixed-size frame, so the growing
    /// circle never changes the pill's width.
    @ViewBuilder private var statusDot: some View {
        let capturing = state.showsCaptureDot
        let red = Color(red: 1, green: 0.23, blue: 0.19)

        ZStack {
            if capturing, !reduceMotion {
                Circle()
                    .fill(red)
                    .frame(width: dotSize, height: dotSize)
                    .scaleEffect(pulsing ? pulseScale : 1)
                    .opacity(pulsing ? 0 : pulseOpacity)
                    .animation(
                        .easeOut(duration: 1.4).repeatForever(autoreverses: false),
                        value: pulsing
                    )
            }
            Circle()
                .fill(capturing ? red : Color(white: 0.48))
                .frame(width: dotSize, height: dotSize)
        }
        .frame(width: control, height: control)
        .onAppear { pulsing = capturing }
        .onChange(of: capturing) { _, now in pulsing = now }
    }
    @ViewBuilder private var content: some View {
        // Cross-fade, not a cut. A frame captured from the reference recording shows the
        // waveform and the text both at partial opacity mid-transition.
        if state.showsWaveform {
            WaveformView(bars: bars, scale: scale)
                .transition(.opacity)
        } else if let text = state.displayText {
            Text(state.isError ? text : preview(of: text))
                .font(.system(size: textSize, weight: .medium))
                .foregroundStyle(state.isError ? Color(white: 0.72) : .white)
                .lineLimit(1)
                .transition(.opacity)
        }
    }
    @ViewBuilder private var trailing: some View {
        if state.showsLatchControls {
            button("checkmark", "Finish and type", .white, .black, action: onCommit)
        } else if let text = state.copyableText {
            button("square.on.square", "Copy", Color(white: 0.23), .white) { onCopy(text) }
        }
    }

    /// The first three words, then an ellipsis.
    ///
    /// The pill is a glance, not a document: it confirms that the right words were heard.
    /// The copy button still carries the whole take, so nothing is lost by showing less.
    /// Error messages are left whole, since a truncated reason is not a reason.
    private func preview(of text: String) -> String {
        let words = text.split(separator: " ", omittingEmptySubsequences: true)
        guard words.count > 3 else { return text }
        return words.prefix(3).joined(separator: " ") + "…"
    }

    private func button(
        _ name: String, _ label: String, _ bg: Color, _ fg: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                Circle().fill(bg).frame(width: control, height: control)
                Image(systemName: name).font(.system(size: glyphSize, weight: .bold)).foregroundStyle(fg)
            }
        }
        .buttonStyle(.plain)
        // Named for what it does. VoiceOver would otherwise read the glyph: "xmark",
        // "checkmark", "square on square".
        .accessibilityLabel(label)
    }
}
