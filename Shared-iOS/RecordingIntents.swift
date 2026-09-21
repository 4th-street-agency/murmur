import AppIntents
import Foundation

/// Pause or resume, from the Live Activity's own button.
///
/// A `LiveActivityIntent` runs inside the app rather than in the widget extension, which
/// is what makes this possible at all: the recorder lives in the app, and an extension
/// could not reach it. The button is a request to the app, not work done in the widget.
struct ToggleRecordingPause: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume recording"
    static let description = IntentDescription("Pauses or resumes the note being recorded.")

    func perform() async throws -> some IntentResult {
        await RecordingControl.shared.toggle()
        return .result()
    }
}

/// The one door the Live Activity's button can knock on.
///
/// Deliberately tiny. Whatever is recording puts a closure here while it runs and takes it
/// away when it stops, so a button pressed after the recording ended does nothing rather
/// than reaching a stale object.
@MainActor
final class RecordingControl {
    static let shared = RecordingControl()
    private init() {}

    private var handler: (() -> Void)?

    func register(_ handler: @escaping () -> Void) { self.handler = handler }
    func deregister() { handler = nil }
    func toggle() { handler?() }
}
