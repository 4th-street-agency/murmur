import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct MurmurWidgets: WidgetBundle {
    var body: some Widget {
        RecordingLiveActivity()
    }
}

/// The recording, on the lock screen and in the Dynamic Island.
///
/// A meeting is exactly the situation where the phone goes face down on a table, so the
/// one thing this has to do is make it obvious that recording is still running. A phone
/// that quietly stopped is worse than one that never started.
struct RecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingAttributes.self) { context in
            LockScreenView(state: context.state, title: context.attributes.noteTitle)
                .activityBackgroundTint(Color.black.opacity(0.4))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PulsingSymbol(state: context.state, size: 22)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Elapsed(state: context.state)
                        .font(.title3.monospacedDigit())
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.noteTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 6) {
                        Text(context.state.phase.label)
                            .font(.caption.weight(.medium))
                        Spacer()
                        PauseButton(state: context.state)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                PulsingSymbol(state: context.state, size: 15)
            } compactTrailing: {
                Elapsed(state: context.state)
                    .font(.caption.monospacedDigit())
                    .frame(maxWidth: 46)
            } minimal: {
                PulsingSymbol(state: context.state, size: 15)
            }
            .keylineTint(.red)
        }
    }
}

/// The animated part.
///
/// `variableColor` is one of the few effects that keeps running inside a Live Activity,
/// which is otherwise a series of still frames. It reads as a level meter without needing
/// the app awake to send one, and a real level would cost a push per frame to draw.
private struct PulsingSymbol: View {
    let state: RecordingAttributes.ContentState
    let size: CGFloat

    var body: some View {
        Image(systemName: state.phase.symbol)
            .font(.system(size: size))
            .foregroundStyle(state.phase == .recording ? .red : .orange)
            .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeating)
    }
}

/// Pauses and resumes the recording without opening the app.
///
/// Hidden while transcribing: there is nothing to pause by then, and a button that does
/// nothing is worse than no button.
private struct PauseButton: View {
    let state: RecordingAttributes.ContentState

    var body: some View {
        if state.phase != .transcribing {
            Button(intent: ToggleRecordingPause()) {
                Image(systemName: state.phase == .paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 36, height: 30)
            }
            .buttonStyle(.bordered)
            .tint(state.phase == .paused ? .green : .red)
        }
    }
}

/// Counts up on its own, from a date, so nothing has to be pushed to keep it moving.
///
/// `Text(timerInterval:)` rather than `Text(_:style:.timer)`. The latter rendered as
/// "<1 minute" on the lock screen, which is a relative description rather than a clock and
/// tells you nothing after the first minute. This form is the one widgets and Live
/// Activities are meant to use, and it ticks without the app being awake.
private struct Elapsed: View {
    let state: RecordingAttributes.ContentState

    var body: some View {
        // `pauseTime` freezes the clock where it stopped. Without it the count would
        // climb through a pause and claim minutes that were never recorded.
        Text(
            timerInterval: state.startedAt...Date.distantFuture,
            pauseTime: state.pausedAt,
            countsDown: false
        )
        .multilineTextAlignment(.trailing)
    }
}

private struct LockScreenView: View {
    let state: RecordingAttributes.ContentState
    let title: String

    var body: some View {
        HStack(spacing: 14) {
            PulsingSymbol(state: state, size: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(state.phase.label)
                    .font(.headline)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Elapsed(state: state)
                .font(.title2.monospacedDigit())
                .foregroundStyle(.primary)
            PauseButton(state: state)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }
}
