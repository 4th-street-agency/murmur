import Testing
@testable import MediaControl

private struct StubSensor: PlaybackSensing {
    let playing: Set<String>
    func bundleIDsPlayingOutput() -> Set<String> { playing }
}

/// A media application that actually answers the key.
///
/// The pauser no longer assumes a toggle worked, it watches for the playback to change, so
/// a sensor that reports the same thing forever describes an application that ignored the
/// key. That is a real case and has its own tests, but it is not the ordinary one, and
/// using it as the default made every test here describe a Mac where pausing never works.
private final class TogglingSensor: PlaybackSensing, @unchecked Sendable {
    private let lock = NSLock()
    private var _playing: Set<String>
    private let whenPlaying: Set<String>

    init(_ playing: Set<String>) {
        _playing = playing
        whenPlaying = playing
    }

    func bundleIDsPlayingOutput() -> Set<String> { lock.withLock { _playing } }

    /// What a media application does when the key reaches it.
    func toggled() {
        lock.withLock { _playing = _playing.isEmpty ? whenPlaying : [] }
    }
}

private final class SpyKeys: MediaKeySending, @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0
    private var _lastSentAt: ContinuousClock.Instant?
    var count: Int { lock.withLock { _count } }
    /// When the most recent toggle was sent, so a test can pin *when*, not just *whether*.
    var lastSentAt: ContinuousClock.Instant? { lock.withLock { _lastSentAt } }
    /// What the key reaches, when anything does.
    var reaches: (@Sendable () -> Void)?
    func sendPlayPause() {
        lock.withLock { _count += 1; _lastSentAt = .now }
        reaches?()
    }
}

import Foundation

/// A reference box, so the test can flip the setting without mutating a captured `var`.
private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

/// Records the waits the pauser asks for instead of sitting through them.
private final class SpyWaits: @unchecked Sendable {
    private let lock = NSLock()
    private var _asked: [Duration] = []
    var asked: [Duration] { lock.withLock { _asked } }
    func wait(_ duration: Duration) async { lock.withLock { _asked.append(duration) } }
}

@MainActor
struct MediaPauserTests {
    /// Built with no resume delay: the delay's own behaviour is tested separately, and
    /// every other test is about which toggles are sent, not when.
    private func pauser(
        playing: Set<String>, enabled: Bool = true, delay: Duration = .zero,
        players: (any PlayerStateReporting)? = nil
    ) -> (SystemMediaPauser, SpyKeys) {
        let keys = SpyKeys()
        let sensor = TogglingSensor(playing)
        keys.reaches = { sensor.toggled() }
        return (SystemMediaPauser(
            sensor: sensor, keys: keys, resumeDelay: delay, players: players,
            isEnabled: { enabled }
        ), keys)
    }

    @Test func itPausesAndResumesWhenSomethingIsPlaying() async {
        let (pauser, keys) = pauser(playing: ["com.apple.Music"])
        pauser.pauseForCapture()
        #expect(keys.count == 1, "should have sent one pause toggle")
        pauser.resumeAfterCapture(routeNeedsRecovery: true)
        await pauser.awaitPendingResume()
        #expect(keys.count == 2, "should have sent the matching resume toggle")
    }

    /// The play/pause key is a toggle, so a spurious send would *start* music.
    @Test func itSendsNothingAtAllWhenNothingIsPlaying() async {
        let (pauser, keys) = pauser(playing: [])
        pauser.pauseForCapture()
        pauser.resumeAfterCapture(routeNeedsRecovery: true)
        await pauser.awaitPendingResume()
        #expect(keys.count == 0, "a toggle with nothing playing would start music")
    }

    @Test func itSendsNothingWhenTheSettingIsOff() async {
        let (pauser, keys) = pauser(playing: ["com.apple.Music"], enabled: false)
        pauser.pauseForCapture()
        pauser.resumeAfterCapture(routeNeedsRecovery: true)
        await pauser.awaitPendingResume()
        #expect(keys.count == 0)
    }

    /// Balanced toggles, for the case where the pause actually paused something.
    ///
    /// This was once "the invariant the whole design rests on", and holding the dictation
    /// key started Music anyway. Balance alone is not enough on a real Mac, because the two
    /// toggles need not reach the same application. What the design rests on now is that a
    /// resume is only owed once playback has been seen to stop; `UndoingAPauseThatStarted`
    /// below covers the case this one cannot.
    @Test func togglesAreBalancedWhenThePauseWorked() async {
        for playing in [Set<String>(), ["com.apple.Music"], ["", "com.spotify.client"]] {
            let (pauser, keys) = pauser(playing: playing)
            pauser.pauseForCapture()
            let afterPause = keys.count
            pauser.resumeAfterCapture(routeNeedsRecovery: true)
            await pauser.awaitPendingResume()
            #expect(keys.count == afterPause * 2,
                    "a pause that stopped something needs exactly one resume (playing: \(playing))")
        }
    }

    @Test func aSecondPauseInTheSameTakeDoesNotDoubleToggle() async {
        let (pauser, keys) = pauser(playing: ["com.apple.Music"])
        pauser.pauseForCapture()
        pauser.pauseForCapture()
        #expect(keys.count == 1, "a second pause would unpause what the first paused")
        pauser.resumeAfterCapture(routeNeedsRecovery: true)
        await pauser.awaitPendingResume()
        #expect(keys.count == 2)
    }

    @Test func aResumeWithoutAPauseNeverSendsAnything() async {
        let (pauser, keys) = pauser(playing: ["com.apple.Music"])
        pauser.resumeAfterCapture(routeNeedsRecovery: true)
        pauser.resumeAfterCapture(routeNeedsRecovery: true)
        await pauser.awaitPendingResume()
        #expect(keys.count == 0, "resuming what we never paused would start music")
    }

    /// Turning the setting off mid-take must not strand paused music.
    @Test func itStillResumesIfTheSettingIsTurnedOffDuringTheTake() async {
        let keys = SpyKeys()
        let enabled = Box(true)
        let sensor = TogglingSensor(["com.apple.Music"])
        keys.reaches = { sensor.toggled() }
        let pauser = SystemMediaPauser(
            sensor: sensor, keys: keys, resumeDelay: .zero, players: nil,
            isEnabled: { enabled.value }
        )
        pauser.pauseForCapture()
        enabled.value = false
        pauser.resumeAfterCapture(routeNeedsRecovery: true)
        await pauser.awaitPendingResume()
        #expect(keys.count == 2, "music paused by Murmur must be put back regardless")
    }

    // MARK: - The resume delay

    /// A Bluetooth headset needs about 1.5s to leave the hands-free profile, so resuming
    /// at once plays the first moment of music thin.
    ///
    /// Measures elapsed time rather than ordering. An earlier version asserted only that
    /// the count was still 1 on the line after `resumeAfterCapture()`, which passes with no
    /// delay at all, because the work happens in a `Task` that cannot have run yet. Deleting
    /// the sleep left that version green.
    @Test func theResumeWaitsForTheAudioRouteToRecover() async {
        let delay = Duration.milliseconds(400)
        let (pauser, keys) = pauser(playing: ["com.apple.Music"], delay: delay)
        pauser.pauseForCapture()

        let askedAt = ContinuousClock.now
        pauser.resumeAfterCapture(routeNeedsRecovery: true)
        await pauser.awaitPendingResume()

        #expect(keys.count == 2, "the resume must still arrive after the delay")
        let sentAt = try! #require(keys.lastSentAt)
        let waited = askedAt.duration(to: sentAt)
        #expect(waited >= delay - .milliseconds(50),
                "resume was sent after \(waited), which is too soon to let the route recover")
    }

    /// The delay opens a window in which the next take can begin. Firing the pending
    /// resume then would unpause in the middle of that take.
    @Test func aTakeStartingInsideTheDelayKeepsTheMusicPaused() async {
        let (pauser, keys) = pauser(playing: ["com.apple.Music"], delay: .milliseconds(400))
        pauser.pauseForCapture()
        pauser.resumeAfterCapture(routeNeedsRecovery: true)
        pauser.pauseForCapture()          // next take begins before the resume fires
        #expect(keys.count == 1, "no second pause: the music is already paused")

        try? await Task.sleep(for: .milliseconds(600))
        #expect(keys.count == 1, "the cancelled resume must never fire")

        pauser.resumeAfterCapture(routeNeedsRecovery: true)
        await pauser.awaitPendingResume()
        #expect(keys.count == 2, "and the debt is still settled when that take ends")
    }

    /// Pins the measured constant, not an arbitrary one.
    ///
    /// 1.5s is what macOS took to switch AirPods Pro back from the hands-free profile to
    /// A2DP (48kHz idle, 24kHz recording, 24kHz still 3s after the engine stopped, 48kHz
    /// ~1.5s after it was released). Shrinking this reintroduces thin-sounding audio on the
    /// first moment of resumed music, and nothing else in the suite would notice, because
    /// every other test injects its own delay.
    @Test func theDefaultDelayMatchesTheMeasuredRouteRecoveryTime() {
        let pauser = SystemMediaPauser(
            sensor: StubSensor(playing: []), keys: SpyKeys(), isEnabled: { true }
        )
        #expect(pauser.configuredResumeDelay >= .milliseconds(1500))
    }

    /// The 1.5s delay exists only to let a Bluetooth headset leave the hands-free profile.
    /// A take recorded on a built-in or wired microphone never caused that switch, so making
    /// the user wait for it is pure latency.
    ///
    /// Asserts on the waits asked for, not on elapsed time. An earlier version required the
    /// key within 200ms, which is a claim about how busy the machine is: anything holding
    /// the main thread that long failed it while the pauser did exactly the right thing.
    /// Every wait goes through the spy, so this also fails if the resume is held behind the
    /// pause's confirmation after that has already been seen.
    @Test func itResumesImmediatelyWhenNoBluetoothRouteWasUsed() async {
        let waits = SpyWaits()
        let keys = SpyKeys()
        let sensor = TogglingSensor(["com.apple.Music"])
        keys.reaches = { sensor.toggled() }
        let pauser = SystemMediaPauser(
            sensor: sensor, keys: keys, resumeDelay: .seconds(30), players: nil,
            wait: { await waits.wait($0) }, isEnabled: { true }
        )
        pauser.pauseForCapture()
        pauser.resumeAfterCapture(routeNeedsRecovery: false)
        await pauser.awaitPendingResume()

        #expect(keys.count == 2)
        #expect(waits.asked == [.zero], "a route that never switched has nothing to wait for")
    }

    @Test func itStillWaitsWhenABluetoothRouteWasUsed() async {
        let delay = Duration.milliseconds(400)
        let (pauser, keys) = pauser(playing: ["com.apple.Music"], delay: delay)
        pauser.pauseForCapture()

        let askedAt = ContinuousClock.now
        pauser.resumeAfterCapture(routeNeedsRecovery: true)
        await pauser.awaitPendingResume()

        let waited = askedAt.duration(to: try! #require(keys.lastSentAt))
        #expect(waited >= delay - .milliseconds(50), "resume waited only \(waited)")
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

// MARK: - Reading the sensor before our own capture starts

/// Counts how many times it was asked.
private final class CountingSensor: PlaybackSensing, @unchecked Sendable {
    private let lock = NSLock()
    private var _asked = 0
    let playing: Set<String>
    var asked: Int { lock.withLock { _asked } }

    init(playing: Set<String>) { self.playing = playing }

    func bundleIDsPlayingOutput() -> Set<String> {
        lock.withLock { _asked += 1 }
        return playing
    }
}

/// A sensor whose answer changes once the microphone is open, the way the real one does.
private final class SensorThatChangesWhenCapturing: PlaybackSensing, @unchecked Sendable {
    var isCapturing = false
    let whenIdle: Set<String>
    let whenCapturing: Set<String>

    init(whenIdle: Set<String>, whenCapturing: Set<String>) {
        self.whenIdle = whenIdle
        self.whenCapturing = whenCapturing
    }

    func bundleIDsPlayingOutput() -> Set<String> { isCapturing ? whenCapturing : whenIdle }
}

@MainActor
private func pauser(
    _ sensor: any PlaybackSensing, _ keys: SpyKeys, enabled: Bool = true
) -> SystemMediaPauser {
    SystemMediaPauser(
        sensor: sensor, keys: keys, resumeDelay: .zero, players: nil, isEnabled: { enabled })
}

@MainActor
@Test func nothingPlayingBeforeTheMicOpensMeansNoToggleIsSent() {
    // The bug, exactly: a silent Mac, and a process that appears only because we started
    // listening. Sending the play/pause key here starts music rather than stopping it.
    let sensor = SensorThatChangesWhenCapturing(
        whenIdle: [], whenCapturing: ["com.apple.CoreSpeech"])
    let keys = SpyKeys()
    let pauser = pauser(sensor, keys)

    pauser.noteWhatIsPlaying()
    sensor.isCapturing = true
    pauser.pauseForCapture()

    #expect(keys.count == 0, "pressed play on a silent Mac")
}

@MainActor
@Test func musicPlayingBeforeTheMicOpensIsStillPaused() {
    // The other half. The reading must not make the feature stop working.
    let sensor = SensorThatChangesWhenCapturing(
        whenIdle: ["com.apple.Music"], whenCapturing: ["com.apple.CoreSpeech"])
    let keys = SpyKeys()
    let pauser = pauser(sensor, keys)

    pauser.noteWhatIsPlaying()
    sensor.isCapturing = true
    pauser.pauseForCapture()

    #expect(keys.count == 1)
}

@MainActor
@Test func withNoReadingItStillAsksTheSensorItself() {
    // A take that never pre-rolled has nothing noted, and must still work.
    let sensor = SensorThatChangesWhenCapturing(
        whenIdle: ["com.apple.Music"], whenCapturing: ["com.apple.Music"])
    let keys = SpyKeys()
    pauser(sensor, keys).pauseForCapture()
    #expect(keys.count == 1)
}

@MainActor
@Test func aReadingIsNotUsedTwice() async {
    // Otherwise a hold that was abandoned describes a take taken minutes later.
    let sensor = SensorThatChangesWhenCapturing(whenIdle: ["com.apple.Music"], whenCapturing: [])
    let keys = SpyKeys()
    let pauser = pauser(sensor, keys)

    pauser.noteWhatIsPlaying()
    sensor.isCapturing = true
    pauser.pauseForCapture()
    #expect(keys.count == 1)

    pauser.resumeAfterCapture(routeNeedsRecovery: false)
    await pauser.awaitPendingResume()
    pauser.pauseForCapture()
    #expect(keys.count == 2, "the second take used the first take's reading")
}

@MainActor
@Test func theSensorIsNotAskedAtAllWhileTheSettingIsOff() {
    // Asserted on the sensor rather than on the keys, because `pauseForCapture` refuses on
    // the same setting anyway: a test watching only the keys passes whether or not the
    // reading is taken. This runs on every press of the hold key.
    let sensor = CountingSensor(playing: ["com.apple.Music"])
    let pauser = pauser(sensor, SpyKeys(), enabled: false)
    pauser.noteWhatIsPlaying()
    #expect(sensor.asked == 0)
}

@MainActor
@Test func theSensorIsAskedOnceWhenTheSettingIsOn() {
    let sensor = CountingSensor(playing: ["com.apple.Music"])
    let pauser = pauser(sensor, SpyKeys())
    pauser.noteWhatIsPlaying()
    #expect(sensor.asked == 1)
    // And the pause uses that answer rather than asking again.
    pauser.pauseForCapture()
    #expect(sensor.asked == 1)
}

@Test func theSensorIgnoresWhatOurOwnListeningBringsUp() {
    // The list that actually gets subtracted, not the constant it is built from. Those
    // were two different things and only one of them was checked.
    let ignored = CoreAudioPlaybackSensor().ignored
    for process in CoreAudioPlaybackSensor.partOfCapturing {
        #expect(ignored.contains(process), "\(process) would still read as media")
    }
    #expect(ignored.contains("com.apple.PowerChime"))
}

// MARK: - When the key does not land where it was aimed

/// A Mac where the key reaches an application that was not playing, and starts it.
///
/// This is what holding the dictation key did. Something with an open output stream, a
/// Chromium app in practice, made the sensor report playback; the key went to the app that
/// owns media keys instead, which was Music, and Music was not playing, so it started.
private final class SensorThatStartsSomethingElse: PlaybackSensing, @unchecked Sendable {
    private let lock = NSLock()
    private var toggles = 0
    let streaming = "com.example.holds-a-stream"
    let startedByTheKey = "com.apple.Music"

    func keyWasSent() { lock.withLock { toggles += 1 } }

    func bundleIDsPlayingOutput() -> Set<String> {
        lock.withLock {
            // An odd number of keys means the one that got them is playing.
            toggles % 2 == 1 ? [streaming, startedByTheKey] : [streaming]
        }
    }
}

/// An application that was sent the key and ignored it, so nothing changed at all.
private struct DeafSensor: PlaybackSensing {
    let playing: Set<String>
    func bundleIDsPlayingOutput() -> Set<String> { playing }
}

@MainActor
struct UndoingAPauseThatStarted {
    /// The bug, as a test: the pause started music, so it is put back at once.
    @Test func aPauseThatStartsSomethingIsUndoneImmediately() async {
        let keys = SpyKeys()
        let sensor = SensorThatStartsSomethingElse()
        keys.reaches = { sensor.keyWasSent() }
        let pauser = SystemMediaPauser(
            sensor: sensor, keys: keys, resumeDelay: .zero, players: nil,
            directable: ["com.example.holds-a-stream", "com.apple.Music"], isEnabled: { true })

        pauser.pauseForCapture()
        await pauser.awaitPendingConfirmation()
        #expect(keys.count == 2, "the toggle that started music must be undone")
        #expect(sensor.bundleIDsPlayingOutput().contains(sensor.startedByTheKey) == false,
                "music must not be left playing")
    }

    /// And nothing is owed afterwards, because nothing of the user's was ever paused.
    /// Sending a resume here is exactly how music starts on its own.
    @Test func andNothingIsOwedAfterwards() async {
        let keys = SpyKeys()
        let sensor = SensorThatStartsSomethingElse()
        keys.reaches = { sensor.keyWasSent() }
        let pauser = SystemMediaPauser(
            sensor: sensor, keys: keys, resumeDelay: .zero, players: nil,
            directable: ["com.example.holds-a-stream", "com.apple.Music"], isEnabled: { true })

        pauser.pauseForCapture()
        await pauser.awaitPendingConfirmation()
        pauser.resumeAfterCapture(routeNeedsRecovery: false)
        await pauser.awaitPendingResume()
        #expect(keys.count == 2, "a resume here would start music all over again")
    }

    /// A take shorter than the window the pause is watched over. The resume has to wait for
    /// the answer rather than fire on a provisional debt.
    @Test func aTakeThatEndsBeforeTheAnswerArrivesStillOwesNothing() async {
        let keys = SpyKeys()
        let sensor = SensorThatStartsSomethingElse()
        keys.reaches = { sensor.keyWasSent() }
        let pauser = SystemMediaPauser(
            sensor: sensor, keys: keys, resumeDelay: .zero, players: nil,
            directable: ["com.example.holds-a-stream", "com.apple.Music"], isEnabled: { true })

        pauser.pauseForCapture()
        // No waiting for the confirmation: the key is released at once, as it is in life.
        pauser.resumeAfterCapture(routeNeedsRecovery: false)
        await pauser.awaitPendingResume()
        await pauser.awaitPendingConfirmation()

        // Both settled before anything is read. Checking the count alone mid-flight passed
        // whether or not the resume waited its turn, which made this test say nothing: the
        // extra toggle simply had not landed yet.
        #expect(keys.count == 2, "the pause and its undo, and nothing more")
        #expect(sensor.bundleIDsPlayingOutput().contains(sensor.startedByTheKey) == false,
                "an odd number of toggles leaves music playing, which is the whole bug")
    }

    /// Nothing acted on the key, so nothing was paused and nothing is owed. Sending the
    /// other half later would be a toggle with no partner.
    @Test func aPauseNothingActedOnOwesNothing() async {
        let keys = SpyKeys()
        let pauser = SystemMediaPauser(
            sensor: DeafSensor(playing: ["com.example.holds-a-stream"]),
            keys: keys, resumeDelay: .zero, players: nil,
            directable: ["com.example.holds-a-stream"], isEnabled: { true })

        pauser.pauseForCapture()
        await pauser.awaitPendingConfirmation()
        pauser.resumeAfterCapture(routeNeedsRecovery: false)
        await pauser.awaitPendingResume()
        #expect(keys.count == 1, "only the pause was sent, and nothing answered it")
    }
}

// MARK: - What the application itself reports

/// Stands in for Music and Spotify: what each last reported, and when.
@MainActor
private final class FakePlayers: PlayerStateReporting {
    private var reports: [String: (state: ReportedPlayerState, at: ContinuousClock.Instant)] = [:]

    func set(_ state: ReportedPlayerState, for bundleID: String) {
        reports[bundleID] = (state, .now)
    }

    func latest(for bundleID: String) -> (state: ReportedPlayerState, at: ContinuousClock.Instant)? {
        reports[bundleID]
    }
}

@MainActor
struct PlayerReportsDecideWhetherAPauseWorked {
    private let music = "com.apple.Music"

    /// The lag, as a test. Music's output stream outlives its pause, so the sensor reports it
    /// as playing for the whole window. Only the application's own report shows the pause.
    @Test func aPauseThatTheStreamHidesIsStillConfirmedAndResumed() async {
        let players = FakePlayers()
        let keys = SpyKeys()
        let music = self.music
        let pauser = SystemMediaPauser(
            sensor: DeafSensor(playing: [music]), keys: keys,
            resumeDelay: .zero, players: players, isEnabled: { true })
        keys.reaches = { MainActor.assumeIsolated { players.set(.paused, for: music) } }

        pauser.pauseForCapture()
        await pauser.awaitPendingConfirmation()
        #expect(keys.count == 1, "only the pause should have been sent")

        pauser.resumeAfterCapture(routeNeedsRecovery: true)
        await pauser.awaitPendingResume()
        #expect(keys.count == 2, "the paused music must be resumed, which needs its report")
    }

    /// Music was already paused before the take, and its stream still lists it as playing.
    /// Toggling would start it, so nothing is sent, and nothing is owed afterwards.
    @Test func aPlayerThatReportedPausedBeforeTheTakeIsNotToggled() async {
        let players = FakePlayers()
        players.set(.paused, for: music)
        let keys = SpyKeys()
        let pauser = SystemMediaPauser(
            sensor: DeafSensor(playing: [music]), keys: keys,
            resumeDelay: .zero, players: players, isEnabled: { true })

        pauser.pauseForCapture()
        #expect(keys.count == 0, "a toggle here would start music that was already paused")

        pauser.resumeAfterCapture(routeNeedsRecovery: true)
        await pauser.awaitPendingResume()
        #expect(keys.count == 0, "nothing was paused, so nothing is resumed")
    }

    /// The user started their music again during the take. Resuming would pause it.
    @Test func aResumeIsSkippedIfThePlayerIsPlayingAgain() async {
        let players = FakePlayers()
        let keys = SpyKeys()
        let music = self.music
        let pauser = SystemMediaPauser(
            sensor: DeafSensor(playing: [music]), keys: keys,
            resumeDelay: .zero, players: players, isEnabled: { true })
        keys.reaches = { MainActor.assumeIsolated { players.set(.paused, for: music) } }

        pauser.pauseForCapture()
        await pauser.awaitPendingConfirmation()
        #expect(keys.count == 1)

        players.set(.playing, for: music)
        pauser.resumeAfterCapture(routeNeedsRecovery: false)
        await pauser.awaitPendingResume()
        #expect(keys.count == 1, "resuming now would pause the music the user just started")
    }

    /// The key started an application that was not playing. It is undone at once, and nothing
    /// is resumed afterwards.
    @Test func aPauseThatReportsSomethingStartedIsUndoneImmediately() async {
        let players = FakePlayers()
        let keys = SpyKeys()
        let music = self.music
        let pauser = SystemMediaPauser(
            sensor: DeafSensor(playing: ["com.example.holds-a-stream"]), keys: keys,
            resumeDelay: .zero, players: players,
            directable: ["com.example.holds-a-stream"], isEnabled: { true })
        keys.reaches = {
            MainActor.assumeIsolated {
                // Music starts on the first key and stops on the undo.
                players.set(keys.count % 2 == 1 ? .playing : .paused, for: music)
            }
        }

        pauser.pauseForCapture()
        await pauser.awaitPendingConfirmation()
        #expect(keys.count == 2, "the key that started music must be undone at once")
        #expect(players.latest(for: music)?.state == .paused, "music must not be left playing")

        pauser.resumeAfterCapture(routeNeedsRecovery: false)
        await pauser.awaitPendingResume()
        #expect(keys.count == 2, "nothing was paused, so nothing is resumed")
    }

    /// No reporter and no change in the sensor: the existing behaviour, unchanged.
    @Test func withNoReporterAPauseThatNothingAnswersStillOwesNothing() async {
        let keys = SpyKeys()
        let pauser = SystemMediaPauser(
            sensor: DeafSensor(playing: [music]), keys: keys,
            resumeDelay: .zero, players: nil, isEnabled: { true })

        pauser.pauseForCapture()
        await pauser.awaitPendingConfirmation()
        pauser.resumeAfterCapture(routeNeedsRecovery: false)
        await pauser.awaitPendingResume()
        #expect(keys.count == 1, "without a report, an unchanged sensor means no effect")
    }
}

// MARK: - Not pressing the key for an application nobody can direct

/// The third time this went wrong, as tests.
///
/// A browser keeps an output stream open while it sits in silence, so CoreAudio lists it
/// and the pauser read that as playback. The key is not addressed to anyone: macOS gives
/// it to whichever application owns media keys, which a browser claims. So the press
/// reached the browser and started a tab. Measured over one log, the key was sent five
/// times for a browser helper and stopped it zero times, against nineteen stops for Music.
@MainActor
struct OnlyPressingForApplicationsItCanDirect {
    private let arc = "company.thebrowser.browser.helper"
    private let music = "com.apple.Music"

    private func pauser(playing: Set<String>) -> (SystemMediaPauser, SpyKeys) {
        let keys = SpyKeys()
        return (SystemMediaPauser(
            sensor: DeafSensor(playing: playing), keys: keys, resumeDelay: .zero,
            players: nil, isEnabled: { true }
        ), keys)
    }

    @Test func aBrowserHoldingAStreamIsNotEnoughToPressAnything() async {
        let (pauser, keys) = pauser(playing: [arc])
        pauser.pauseForCapture()
        await pauser.awaitPendingConfirmation()
        #expect(keys.count == 0, "pressing here is what started the browser playing")
    }

    @Test func andNothingIsOwedSoNoKeyArrivesLaterEither() async {
        let (pauser, keys) = pauser(playing: [arc])
        pauser.pauseForCapture()
        await pauser.awaitPendingConfirmation()
        pauser.resumeAfterCapture(routeNeedsRecovery: false)
        await pauser.awaitPendingResume()
        #expect(keys.count == 0)
    }

    /// The case that has always worked must keep working, or this is a fix that removes
    /// the feature rather than repairing it.
    @Test func musicIsStillPaused() async {
        let (pauser, keys) = pauser(playing: [music])
        pauser.pauseForCapture()
        #expect(keys.count == 1)
    }

    /// One application worth directing is enough. A browser streaming beside Music must
    /// not veto the pause, or the fix trades one silent failure for another.
    @Test func aBrowserStreamingBesideMusicDoesNotStopThePause() async {
        let (pauser, keys) = pauser(playing: [music, arc])
        pauser.pauseForCapture()
        #expect(keys.count == 1)
    }

    /// Spotify, so the list is not one application wide by accident.
    @Test func spotifyCountsToo() async {
        let (pauser, keys) = pauser(playing: ["com.spotify.client"])
        pauser.pauseForCapture()
        #expect(keys.count == 1)
    }
}
