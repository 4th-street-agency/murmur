import Foundation
import MurmurCore

/// Which notes may be deleted, and which one must not be.
///
/// The rule, away from either app's view layer, because both apps have a delete and both
/// can be recording while it is used. A note being recorded into is the one file the app
/// is about to write a transcript to; moving it to the trash mid-take leaves a running
/// recorder with nowhere to put what it heard, and the user with neither the note nor an
/// explanation.
public enum NoteDeletion {
    /// The notes it is safe to move to the trash.
    ///
    /// - Parameter recording: the note currently being recorded into, or nil when nothing
    ///   is. Passing nil allows everything, which is the ordinary case.
    public static func allowed(_ notes: [Note], recording: Note?) -> [Note] {
        guard let recording else { return notes }
        return notes.filter { $0.id != recording.id }
    }

    /// The ones that were refused, so the app can say why rather than silently doing less
    /// than it was asked.
    public static func refused(_ notes: [Note], recording: Note?) -> [Note] {
        guard let recording else { return [] }
        return notes.filter { $0.id == recording.id }
    }
}
