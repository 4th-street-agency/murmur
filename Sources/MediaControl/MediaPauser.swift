import AppKit
import Foundation
import MurmurCore

/// Sends the system-wide play/pause key.
public protocol MediaKeySending: Sendable {
    func sendPlayPause()
}

/// Pauses whatever is playing for the duration of a take, and puts it back.
@MainActor
public protocol MediaPausing: AnyObject, Sendable {
    /// Asks what is playing now, before anything of ours opens an input.
    ///
    /// Optional to implement. A pauser that samples at the moment it pauses is still
    /// correct as long as nothing of ours has started by then, which stopped being true
    /// when the microphone began opening during the hold threshold.
    func noteWhatIsPlaying()
    func pauseForCapture()
    func resumeAfterCapture(routeNeedsRecovery: Bool)
}

public extension MediaPausing {
    func noteWhatIsPlaying() {}
}

/// Posts `NX_KEYTYPE_PLAY` the way the keyboard does.
///
/// Delivery requires the posting process to be trusted for Accessibility. Murmur already
/// is, since the hotkey tap needs it; a process that is not trusted has the event dropped
/// silently, with no error to observe.
public struct SystemMediaKeySender: MediaKeySending {
    private static let playKey: Int32 = 16

    public init() {}

    public func sendPlayPause() {
        MainActor.assumeIsolated {
            for isDown in [true, false] {
                let data1 = Int((Self.playKey << 16) | ((isDown ? 0x0a : 0x0b) << 8))
                guard let event = NSEvent.otherEvent(
                    with: .systemDefined,
                    location: .zero,
                    modifierFlags: NSEvent.ModifierFlags(rawValue: isDown ? 0xa00 : 0xb00),
                    timestamp: 0,
                    windowNumber: 0,
                    context: nil,
                    subtype: 8,
                    data1: data1,
                    data2: -1
                ) else { return }
                event.cgEvent?.post(tap: .cghidEventTap)
            }
        }
    }
}

/// Pauses media while a take is being captured.
///
/// The play/pause key is a toggle, not a "pause" command, and nothing on macOS will tell
/// an unentitled app whether media is playing with complete certainty.
///
/// This used to rest on **balanced toggles**: a resume sent if and only if a pause was
/// sent, so that a toggle which started something would be undone by its partner. That
/// argument is wrong, and holding the dictation key started Music because of it. It
/// assumes both toggles reach the same application. They need not: the key goes to
/// whichever app currently owns media keys, and the first toggle can change which app
/// that is. Pausing what was playing makes something else the media-key target, so the
/// partner lands elsewhere and the Mac does not come back to where it started.
///
/// What is relied on instead is **measurement**. After the pause toggle this watches what
/// actually happened, and only owes a resume if it saw playback stop. If it sees playback
/// *start*, the toggle did the opposite of what was asked, so it is undone at once and
/// nothing is owed. Nothing here assumes where a key went; it reads what changed.
///
/// Measurement alone misses Music. Its output stream stays open for a while after it pauses,
/// so the sensor keeps listing it as playing and a pause that did work looks like one that
/// did nothing. Music and Spotify also post a notification on every change of playback
/// state, which says what they are doing rather than what reaches the speakers. That report
/// is the second signal. It is only believed when it is dated after the toggle, so a state
/// from before the take cannot be mistaken for the answer to it.
@MainActor
public final class SystemMediaPauser: MediaPausing {
    private let sensor: any PlaybackSensing
    private let keys: any MediaKeySending
    private let players: (any PlayerStateReporting)?
    private let isEnabled: @MainActor () -> Bool
    /// Who the key may be pressed for. See `directableByDefault`.
    private let directable: Set<String>
    private let resumeDelay: Duration
    /// How time passes. A seam so a test can ask how long was waited for without timing it.
    private let wait: @Sendable (Duration) async -> Void

    /// Whether a pause toggle has been sent that still owes a resume toggle.
    private var owesResume = false

    /// When the pause toggle was sent. A report dated before it describes the old state.
    private var pausedAt: ContinuousClock.Instant?

    /// The applications the pause was confirmed for. A resume puts back exactly these.
    private var pausedBundles: Set<String> = []

    /// A resume that has been asked for but is waiting out `resumeDelay`.
    private var resumeTask: Task<Void, Never>?

    /// What was playing before our own capture started, and when that was asked.
    ///
    /// The reading has to be taken before the microphone opens. Once it has, processes
    /// that exist only because we are listening show up as sending output, and the pauser
    /// presses play on a silent Mac. Dated so a reading left behind by a hold that never
    /// became a take cannot be used minutes later to describe a different moment.
    private var noted: (playing: Set<String>, at: Date)?

    /// How long a reading stays worth using.
    private static let notedWindow: TimeInterval = 5

    /// A pause toggle that has been sent and not yet shown to have worked.
    private var confirmTask: Task<Void, Never>?

    /// How long to watch a toggle for an effect, and how often to look.
    ///
    /// Polled rather than slept through, because the answer usually arrives in well under
    /// the window and waiting out a fixed delay would hold the resume behind it. A second
    /// is long enough for an application to act on a key it was sent; past that, assuming
    /// it never will is the safer reading.
    private static let confirmWindow: Duration = .seconds(1)
    private static let confirmInterval: Duration = .milliseconds(100)

    public init(
        sensor: any PlaybackSensing = CoreAudioPlaybackSensor(),
        keys: any MediaKeySending = SystemMediaKeySender(),
        resumeDelay: Duration = .milliseconds(1500),
        players: (any PlayerStateReporting)? = DistributedPlayerStateObserver(),
        directable: Set<String> = SystemMediaPauser.directableByDefault,
        wait: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        isEnabled: @escaping @MainActor () -> Bool
    ) {
        self.sensor = sensor
        self.keys = keys
        self.resumeDelay = resumeDelay
        self.players = players
        self.directable = directable
        self.wait = wait
        self.isEnabled = isEnabled
    }

    /// The applications this will press the key for.
    ///
    /// Deliberately short, and deliberately the ones that report their own playback, which
    /// is the only way to know whether the press worked. Widening it is a decision to make
    /// on evidence: a skipped pause logs what was streaming, so a player worth adding turns
    /// up in the log by name rather than by assumption.
    public static let directableByDefault: Set<String> = [
        "com.apple.Music",
        "com.spotify.client",
    ]

    public func noteWhatIsPlaying() {
        guard !owesResume, isEnabled() else { return }
        noted = (sensor.bundleIDsPlayingOutput(), Date())
    }

    public func pauseForCapture() {
        // A take starting inside the resume delay cancels that resume rather than sending a
        // second pause. The music is still paused and the debt is still owed, so toggling
        // again here would unpause mid-take and leave the resume to pause it afterwards,
        // which is the failure inverted.
        resumeTask?.cancel()
        resumeTask = nil

        // Every gate says why it closed. This path had no logging at all, so "music did
        // not pause" was four possible causes with nothing to separate them, and the one
        // it turned out to be could not be guessed from the outside.
        guard !owesResume else {
            Log.event("media.pause.skipped", ["reason": "already paused by this take"])
            return
        }
        guard isEnabled() else {
            Log.event("media.pause.skipped", ["reason": "turned off in settings"])
            return
        }
        let heard = usableNote() ?? sensor.bundleIDsPlayingOutput()
        noted = nil
        // A paused application can keep its output stream open, so the sensor still lists it.
        // Its own report is the better evidence, and an application that reported paused is
        // not playing, whatever the stream says.
        let reportedPaused = heard.filter(reportedNotPlaying)
        let playing = heard.subtracting(reportedPaused)
        let reportedPausedText = reportedPaused.sorted().joined(separator: ",")
        guard !playing.isEmpty else {
            Log.event("media.pause.skipped", [
                "reason": "nothing playing",
                "reportedPaused": reportedPausedText,
            ])
            return
        }
        // And nothing is pressed for an application whose playback cannot be established.
        //
        // The key is not addressed to anyone: macOS gives it to whichever application owns
        // media keys. So pressing it is only reasonable when something is really playing,
        // and for most of what CoreAudio lists that cannot be known. A browser holds an
        // output stream open while silent, so it is listed, the key is sent, the browser
        // takes it because browsers claim media keys, and a tab starts playing. That is
        // dictation starting music rather than stopping it, which is how this went wrong
        // three times.
        //
        // Measured over this log: the key was sent 26 times for Music and stopped it 19
        // times, and sent 5 times for a browser helper and stopped it never. Refusing to
        // press for the unverifiable loses nothing that has ever worked.
        let verifiable = playing.filter(directable.contains)
        guard !verifiable.isEmpty else {
            Log.event("media.pause.skipped", [
                "reason": "nothing playing that can be verified",
                "streaming": playing.sorted().joined(separator: ","),
            ])
            return
        }
        // Owed provisionally. Whether it is really owed is settled by watching what the
        // toggle does, and a resume waits for that to be settled before it fires.
        owesResume = true
        let sentAt = ContinuousClock.now
        pausedAt = sentAt
        pausedBundles = []
        Log.event("media.pause", [
            "playing": playing.sorted().joined(separator: ","),
            "reportedPaused": reportedPausedText,
        ])
        keys.sendPlayPause()
        confirmTask = Task { [weak self] in
            await self?.confirmPause(of: playing, pausedAt: sentAt)
        }
    }

    /// Watches what the pause toggle did, and undoes it if it did the opposite.
    ///
    /// Three outcomes, and only one of them owes a resume:
    ///
    /// - Something stopped. The toggle landed where it was meant to, so a resume is owed.
    ///   Either the output went quiet, or the application reported that it had paused.
    /// - Something started. The key reached an application that was not playing and
    ///   started it, which is the bug this exists for. It is undone immediately, and
    ///   nothing is owed, because nothing of the user's was paused.
    /// - Nothing changed. No application acted on the key. Sending another later would be
    ///   a toggle with no partner, which is how music starts on its own, so nothing is
    ///   owed either. This is only concluded once neither signal has seen anything.
    private func confirmPause(of before: Set<String>, pausedAt: ContinuousClock.Instant) async {
        let deadline = pausedAt + Self.confirmWindow
        let candidates = before.union(DistributedPlayerStateObserver.reportingBundleIDs)
        while true {
            let now = sensor.bundleIDsPlayingOutput()
            let reports = Dictionary(uniqueKeysWithValues: candidates.compactMap { bundleID in
                reported(bundleID, since: pausedAt).map { (bundleID, $0) }
            })

            let startedByReport = candidates.filter { !before.contains($0) && reports[$0] == .playing }
            let started = now.subtracting(before).union(startedByReport)
            if !started.isEmpty {
                Log.event("media.pause.undone", [
                    "started": started.sorted().joined(separator: ","),
                    "via": startedByReport.isEmpty ? "output" : "report",
                ])
                owesResume = false
                pausedBundles = []
                keys.sendPlayPause()
                return
            }

            let stoppedByReport = before.filter { reports[$0] == .paused || reports[$0] == .stopped }
            let stopped = before.subtracting(now).union(stoppedByReport)
            if !stopped.isEmpty {
                pausedBundles = stopped
                Log.event("media.pause.confirmed", [
                    "stopped": stopped.sorted().joined(separator: ","),
                    "via": stoppedByReport.isEmpty ? "output" : "report",
                ])
                return
            }

            guard ContinuousClock.now < deadline else { break }
            await wait(Self.confirmInterval)
            guard !Task.isCancelled else { return }
        }
        Log.event("media.pause.noEffect", [
            "stillPlaying": before.sorted().joined(separator: ","),
        ])
        owesResume = false
    }

    /// Whether an application has reported itself as not playing.
    private func reportedNotPlaying(_ bundleID: String) -> Bool {
        guard let report = players?.latest(for: bundleID) else { return false }
        return report.state != .playing
    }

    /// What `bundleID` reported, but only if it reported at or after `since`.
    private func reported(_ bundleID: String, since: ContinuousClock.Instant) -> ReportedPlayerState? {
        guard let report = players?.latest(for: bundleID), report.at >= since else { return nil }
        return report.state
    }

    /// Put the music back, after giving the audio route time to recover if it needs to.
    ///
    /// Releasing the microphone is not instant on a Bluetooth headset: macOS needs roughly
    /// 1.5s to switch back from the hands-free profile to A2DP, measured on AirPods Pro.
    /// Resuming at once means the first moment of music plays mono at half rate and sounds
    /// thin, so the resume waits the route out and comes back clean. A take recorded on a
    /// built-in or wired microphone never caused that switch, so `routeNeedsRecovery` lets
    /// the caller skip the wait entirely in that case.
    public func resumeAfterCapture(routeNeedsRecovery: Bool) {
        // Deliberately not gated on `isEnabled`. Turning the setting off mid-take must not
        // strand paused music: the debt is owed by the toggle already sent, not by the
        // setting's current value.
        guard owesResume, resumeTask == nil else {
            Log.event("media.resume.skipped", [
                "reason": owesResume ? "already on its way" : "nothing was paused",
            ])
            return
        }
        // The delay is a Bluetooth profile-switch allowance, not a general settling time.
        // A take that never opened a Bluetooth input has nothing to wait for.
        let delay = routeNeedsRecovery ? resumeDelay : .zero
        resumeTask = Task { [weak self, wait] in
            await wait(delay)
            guard !Task.isCancelled else { return }
            // Waits for the pause to be confirmed. The debt is only real once Murmur's own
            // toggle has been seen to work, and a take shorter than the watch window would
            // otherwise resume a pause that is about to be undone.
            await self?.confirmTask?.value
            guard !Task.isCancelled else { return }
            self?.finishResume()
        }
    }

    /// The reading taken before our capture started, if it is still describing now.
    private func usableNote() -> Set<String>? {
        guard let noted, Date().timeIntervalSince(noted.at) < Self.notedWindow else { return nil }
        return noted.playing
    }

    private func finishResume() {
        guard owesResume else {
            // Reached when watching the pause showed it paused nothing. Logged rather than
            // returned quietly, because "the music never came back" and "the music was
            // never stopped" look identical from outside and want different fixes.
            resumeTask = nil
            Log.event("media.resume.skipped", ["reason": "the pause turned out to pause nothing"])
            return
        }
        // The user may have started their music again during the take. Sending the toggle now
        // would pause it, so the debt is cleared instead.
        if let pausedAt, playingAgainSince(pausedAt) {
            owesResume = false
            pausedBundles = []
            resumeTask = nil
            Log.event("media.resume.skipped", ["reason": "already playing again"])
            return
        }
        owesResume = false
        resumeTask = nil
        Log.event("media.resume")
        keys.sendPlayPause()
    }

    /// Whether every application this pause stopped, and that has reported since, is playing.
    private func playingAgainSince(_ pausedAt: ContinuousClock.Instant) -> Bool {
        let reports = pausedBundles.compactMap { reported($0, since: pausedAt) }
        return !reports.isEmpty && reports.allSatisfy { $0 == .playing }
    }

    /// The delay this pauser was built with.
    var configuredResumeDelay: Duration { resumeDelay }

    /// Test seam: wait for a scheduled resume to run, instead of sleeping in the test.
    func awaitPendingResume() async { await resumeTask?.value }

    /// Test seam: wait for a pause to be confirmed or undone.
    func awaitPendingConfirmation() async { await confirmTask?.value }
}
