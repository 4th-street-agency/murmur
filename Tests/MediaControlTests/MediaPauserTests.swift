import Testing
@testable import MediaControl

private struct StubSensor: PlaybackSensing {
    let playing: Set<String>
    func bundleIDsPlayingOutput() -> Set<String> { playing }
}

private final class SpyKeys: MediaKeySending, @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0
    var count: Int { lock.withLock { _count } }
    func sendPlayPause() { lock.withLock { _count += 1 } }
}

import Foundation

/// A reference box, so the test can flip the setting without mutating a captured `var`.
private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

@MainActor
struct MediaPauserTests {
    private func pauser(
        playing: Set<String>, enabled: Bool = true
    ) -> (SystemMediaPauser, SpyKeys) {
        let keys = SpyKeys()
        return (SystemMediaPauser(
            sensor: StubSensor(playing: playing), keys: keys, isEnabled: { enabled }
        ), keys)
    }

    @Test func itPausesAndResumesWhenSomethingIsPlaying() {
        let (pauser, keys) = pauser(playing: ["com.apple.Music"])
        pauser.pauseForCapture()
        #expect(keys.count == 1, "should have sent one pause toggle")
        pauser.resumeAfterCapture()
        #expect(keys.count == 2, "should have sent the matching resume toggle")
    }

    /// The play/pause key is a toggle, so a spurious send would *start* music.
    @Test func itSendsNothingAtAllWhenNothingIsPlaying() {
        let (pauser, keys) = pauser(playing: [])
        pauser.pauseForCapture()
        pauser.resumeAfterCapture()
        #expect(keys.count == 0, "a toggle with nothing playing would start music")
    }

    @Test func itSendsNothingWhenTheSettingIsOff() {
        let (pauser, keys) = pauser(playing: ["com.apple.Music"], enabled: false)
        pauser.pauseForCapture()
        pauser.resumeAfterCapture()
        #expect(keys.count == 0)
    }

    /// The invariant the whole design rests on.
    @Test func togglesAreAlwaysBalancedHoweverTheTakeUnfolds() {
        for playing in [Set<String>(), ["com.apple.Music"], ["", "com.spotify.client"]] {
            let (pauser, keys) = pauser(playing: playing)
            pauser.pauseForCapture()
            let afterPause = keys.count
            pauser.resumeAfterCapture()
            #expect(keys.count == afterPause * 2,
                    "every pause toggle needs exactly one resume toggle (playing: \(playing))")
        }
    }

    @Test func aSecondPauseInTheSameTakeDoesNotDoubleToggle() {
        let (pauser, keys) = pauser(playing: ["com.apple.Music"])
        pauser.pauseForCapture()
        pauser.pauseForCapture()
        #expect(keys.count == 1, "a second pause would unpause what the first paused")
        pauser.resumeAfterCapture()
        #expect(keys.count == 2)
    }

    @Test func aResumeWithoutAPauseNeverSendsAnything() {
        let (pauser, keys) = pauser(playing: ["com.apple.Music"])
        pauser.resumeAfterCapture()
        pauser.resumeAfterCapture()
        #expect(keys.count == 0, "resuming what we never paused would start music")
    }

    /// Turning the setting off mid-take must not strand paused music.
    @Test func itStillResumesIfTheSettingIsTurnedOffDuringTheTake() {
        let keys = SpyKeys()
        let enabled = Box(true)
        let pauser = SystemMediaPauser(
            sensor: StubSensor(playing: ["com.apple.Music"]), keys: keys,
            isEnabled: { enabled.value }
        )
        pauser.pauseForCapture()
        enabled.value = false
        pauser.resumeAfterCapture()
        #expect(keys.count == 2, "music paused by Murmur must be put back regardless")
    }

    /// Runs against the live system, so it pins what must never appear rather than a
    /// fixed answer: whatever is or is not playing on this machine right now, a chime
    /// daemon or Murmur itself must never be the reason a take pauses media.
    @Test func theSensorNeverReportsChimeDaemonsOrMurmurItself() {
        let sensor = CoreAudioPlaybackSensor(ignoring: ["com.example.chime"])
        let playing = sensor.bundleIDsPlayingOutput()
        for excluded in ["com.apple.PowerChime", "systemsoundserverd", "com.example.chime"] {
            #expect(!playing.contains(excluded), "\(excluded) must never count as media")
        }
        if let own = Bundle.main.bundleIdentifier {
            #expect(!playing.contains(own), "Murmur must never pause for its own audio")
        }
    }
}
