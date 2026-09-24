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
/// an unentitled app whether media is playing with complete certainty. The safety property
/// here is therefore not perfect detection but **balanced toggles**: a resume is sent if
/// and only if a pause was sent, exactly once each. If the sensor is ever wrong and a
/// toggle starts something instead of stopping it, the matching toggle stops it again, so
/// the system always ends a take in the state it began it.
@MainActor
public final class SystemMediaPauser: MediaPausing {
    private let sensor: any PlaybackSensing
    private let keys: any MediaKeySending
    private let isEnabled: @MainActor () -> Bool
    private let resumeDelay: Duration

    /// Whether a pause toggle has been sent that still owes a resume toggle.
    private var owesResume = false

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

    public init(
        sensor: any PlaybackSensing = CoreAudioPlaybackSensor(),
        keys: any MediaKeySending = SystemMediaKeySender(),
        resumeDelay: Duration = .milliseconds(1500),
        isEnabled: @escaping @MainActor () -> Bool
    ) {
        self.sensor = sensor
        self.keys = keys
        self.resumeDelay = resumeDelay
        self.isEnabled = isEnabled
    }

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
        let playing = usableNote() ?? sensor.bundleIDsPlayingOutput()
        noted = nil
        guard !playing.isEmpty else {
            Log.event("media.pause.skipped", ["reason": "nothing playing"])
            return
        }
        owesResume = true
        Log.event("media.pause", ["playing": playing.sorted().joined(separator: ",")])
        keys.sendPlayPause()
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
        resumeTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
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
        guard owesResume else { return }
        owesResume = false
        resumeTask = nil
        Log.event("media.resume")
        keys.sendPlayPause()
    }

    /// The delay this pauser was built with.
    var configuredResumeDelay: Duration { resumeDelay }

    /// Test seam: wait for a scheduled resume to run, instead of sleeping in the test.
    func awaitPendingResume() async { await resumeTask?.value }
}
