import ActivityKit
import Foundation

/// What the Live Activity knows about a recording in progress.
///
/// Lives in its own folder because it is compiled into both the app and the widget
/// extension, and because ActivityKit does not exist on macOS, so it cannot sit in the
/// `Shared` folder the Mac app also builds.
struct RecordingAttributes: ActivityAttributes {
    /// The parts that change while the activity is on screen.
    struct ContentState: Codable, Hashable {
        /// When the recording began.
        ///
        /// Sent as a date rather than a running count so the Dynamic Island can tick its
        /// own timer. A duration would have to be pushed every second, which would wake
        /// the app once a second to say nothing new.
        var startedAt: Date
        /// When the recording was paused, or nil while it is running.
        ///
        /// Carried so the clock can be frozen where it stopped. Without it the elapsed
        /// time would keep climbing through a pause and claim to have recorded minutes
        /// that were thrown away.
        var pausedAt: Date?
        var phase: Phase

        enum Phase: String, Codable, Hashable {
            case recording
            case paused
            case transcribing

            var label: String {
                switch self {
                case .recording: "Recording"
                case .paused: "Paused"
                case .transcribing: "Transcribing"
                }
            }

            var symbol: String {
                switch self {
                case .recording: "waveform"
                case .paused: "pause.circle"
                case .transcribing: "text.viewfinder"
                }
            }
        }
    }

    /// Fixed for the life of the activity.
    var noteTitle: String
}
