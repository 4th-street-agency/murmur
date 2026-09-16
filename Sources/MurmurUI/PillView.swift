import SwiftUI

public struct PillView: View {
    let state: PillState
    let bars: [Float]

    // Geometry. The inset is derived, not chosen: a capsule's end cap is a semicircle of
    // radius height/2, so a circular control is concentric with it only when inset by
    // capsuleRadius - controlRadius. At 12pt the button centre sat 3pt inside the cap
    // centre, which read as a larger gap at the corners than above and below.
    private let height: CGFloat = 44
    private let control: CGFloat = 26
    private var capsuleRadius: CGFloat { height / 2 }
    private var inset: CGFloat { capsuleRadius - control / 2 }
    private let gap: CGFloat = 10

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
    }

    private var trailingExists: Bool { state.showsLatchControls || state.copyableText != nil }

    @ViewBuilder private var leading: some View {
        if state.showsLatchControls {
            button("xmark", Color(white: 0.23), .white, action: onCancel)
        } else {
            Circle()
                .fill(state.showsCaptureDot ? Color(red: 1, green: 0.23, blue: 0.19)
                                            : Color(white: 0.48))
                .frame(width: 9, height: 9)
        }
    }
    @ViewBuilder private var content: some View {
        if state.showsWaveform {
            WaveformView(bars: bars)
        } else if let text = state.displayText {
            Text(text)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(state.isError ? Color(white: 0.72) : .white)
                .lineLimit(1)
        }
    }
    @ViewBuilder private var trailing: some View {
        if state.showsLatchControls {
            button("checkmark", .white, .black, action: onCommit)
        } else if let text = state.copyableText {
            button("square.on.square", Color(white: 0.23), .white) { onCopy(text) }
        }
    }

    private func button(
        _ name: String, _ bg: Color, _ fg: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                Circle().fill(bg).frame(width: control, height: control)
                Image(systemName: name).font(.system(size: 12, weight: .bold)).foregroundStyle(fg)
            }
        }
        .buttonStyle(.plain)
    }
}
