import Foundation

/// Decides, from nothing but who is holding the microphone, whether the call a recording
/// belongs to has ended.
///
/// The two triggers that suggest themselves first were both rejected, by the user who
/// asked for this and on his own reasoning. A calendar end time is wrong whenever a
/// meeting runs long, which is most of them. Silence is wrong whenever a conversation has
/// a lull. Both would stop a recording that was still wanted.
///
/// What a call does have is a hold on the microphone, taken when it starts and dropped
/// when it ends. Murmur is holding the microphone too, for its own recording, so what it
/// watches is the *other* holder. A meeting running long does not matter, because nothing
/// here is keyed to the clock, and a lull does not matter, because nobody hangs up during
/// one.
///
/// Two rules keep a wrong stop expensive to reach, because a wrong stop loses recording
/// that cannot be got back:
///
/// - **Nothing is decided until a call has been seen.** The detector arms only after
///   something has held the microphone continuously for `arming`. An empty microphone is
///   the normal state of a Mac, and on its own it is never evidence that a meeting
///   finished. A note recorded nowhere near a call is therefore left alone entirely.
/// - **A release has to last.** Once armed, the microphone has to come free and stay free
///   for `settling`. A device change or a reloaded page drops the hold for a moment, and
///   recording a half minute of nothing after a call is free where stopping early is not.
///
/// Anything at all holding the microphone keeps the recording alive, not just the app the
/// call began in. Screen sharing, a second window and moving the call to another app all
/// look like a different holder, and reading one of those as the end of the meeting is the
/// expensive mistake.
public struct MeetingEndDetector: Sendable {
    public enum State: Equatable, Sendable {
        /// No call has been seen yet, so there is nothing whose ending could be detected.
        case watching
        /// Something has held the microphone long enough to be a call. Now watching for
        /// it to let go.
        case inACall
        /// The hold is gone and stayed gone. The meeting is over.
        case ended
    }

    /// How long a hold has to last before it counts as a call.
    public let arming: Duration
    /// How long the microphone has to stay free before that counts as the end of one.
    public let settling: Duration

    public private(set) var state: State = .watching
    /// Everything seen holding the microphone while the detector was arming.
    ///
    /// Kept so the log can name the app the decision was about. The first real call is
    /// what says whether a browser's hold tracks a meeting cleanly, and a decision with
    /// no record of what it saw cannot be checked afterwards.
    public private(set) var callHolders: Set<String> = []

    private var heldSince: ContinuousClock.Instant?
    private var freeSince: ContinuousClock.Instant?

    public init(arming: Duration = .seconds(15), settling: Duration = .seconds(30)) {
        self.arming = arming
        self.settling = settling
    }

    /// Takes one reading and says where that leaves things.
    @discardableResult
    public mutating func observe(
        holders: Set<String>, at now: ContinuousClock.Instant
    ) -> State {
        switch state {
        case .ended:
            break
        case .watching:
            if holders.isEmpty {
                heldSince = nil
                callHolders = []
            } else {
                let since = heldSince ?? now
                heldSince = since
                callHolders.formUnion(holders)
                if now - since >= arming { state = .inACall }
            }
        case .inACall:
            if holders.isEmpty {
                let since = freeSince ?? now
                freeSince = since
                if now - since >= settling { state = .ended }
            } else {
                freeSince = nil
            }
        }
        return state
    }
}
