import SwiftUI

public struct PillView: View {
    let state: PillState
    let bars: [Float]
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
        HStack(spacing: 10) {
            leading
            content
            trailing
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(
            Capsule().fill(Color(red: 0.06, green: 0.06, blue: 0.06))
        )
        .overlay(
            Capsule().strokeBorder(Color(white: 0.16), lineWidth: 1)
        )
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: state)
    }

    @ViewBuilder private var leading: some View {
        if state.showsLatchControls {
            circleButton(systemName: "xmark", background: Color(white: 0.23),
                         foreground: .white, action: onCancel)
        } else {
            Circle()
                .fill(state.showsCaptureDot
                      ? Color(red: 1.0, green: 0.23, blue: 0.19)
                      : Color(white: 0.48))
                .frame(width: 9, height: 9)
        }
    }

    @ViewBuilder private var content: some View {
        if state.showsWaveform {
            WaveformView(bars: bars).transition(.opacity)
        } else if let text = state.copyableText {
            Text(text)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .transition(.opacity)
        }
    }

    @ViewBuilder private var trailing: some View {
        if state.showsLatchControls {
            circleButton(systemName: "checkmark", background: .white,
                         foreground: .black, action: onCommit)
        } else if let text = state.copyableText {
            circleButton(systemName: "square.on.square", background: Color(white: 0.23),
                         foreground: .white) { onCopy(text) }
        }
    }

    private func circleButton(
        systemName: String,
        background: Color,
        foreground: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                Circle().fill(background).frame(width: 26, height: 26)
                Image(systemName: systemName)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(foreground)
            }
        }
        .buttonStyle(.plain)
    }
}
