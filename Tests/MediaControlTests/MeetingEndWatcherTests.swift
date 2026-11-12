import Foundation
import Testing
@testable import MediaControl

/// A microphone whose holders a test can change by hand.
private final class StubMicrophone: MicrophoneSensing, @unchecked Sendable {
    private let lock = NSLock()
    private var _holders: Set<String>

    init(_ holders: Set<String> = []) { _holders = holders }

    var holders: Set<String> {
        get { lock.withLock { _holders } }
        set { lock.withLock { _holders = newValue } }
    }

    /// How many times it has been asked, so a test can tell a watcher that stopped
    /// looking from one that stopped acting on what it sees.
    var reads: Int { lock.withLock { _reads } }
    private var _reads = 0

    func microphoneHolders() -> MicrophoneHolders {
        lock.withLock { _reads += 1 }
        return MicrophoneHolders(named: holders)
    }
}

private struct Timeline {
    private let start = ContinuousClock.now
    func at(_ seconds: Int) -> ContinuousClock.Instant { start + .seconds(seconds) }
}

@MainActor
@Suite("Watching a recording for the end of the call it belongs to")
struct MeetingEndWatcherTests {
    /// Waits for something to become true, rather than for a number of milliseconds to
    /// pass.
    ///
    /// The loop tests below used to sleep for a budget and then assert. That is a bet that
    /// a two millisecond poll gets its turn when the test says so, and under a full suite
    /// it does not: both of them passed alone and failed when the whole suite ran. What
    /// they are actually about is that the loop looks at all. How long a decision waits is
    /// the detector's business and is pinned exactly, on a clock a test holds, in
    /// `MeetingEndDetectorTests`.
    private func eventually(
        within timeout: Duration = .seconds(5),
        _ condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return condition()
    }

    /// Long enough that a running loop polling every two milliseconds would certainly have
    /// looked again. Used only for the assertions that something did *not* happen, where a
    /// slow machine makes the test pass rather than fail.
    private static let longEnoughToHaveLooked = Duration.milliseconds(150)

    private func watcher(
        _ microphone: StubMicrophone
    ) -> (MeetingEndWatcher, @MainActor () -> Int) {
        let stops = Counter()
        let watcher = MeetingEndWatcher(
            sensor: microphone,
            detector: MeetingEndDetector(arming: .seconds(15), settling: .seconds(30)))
        watcher.onEnd = { stops.bump() }
        return (watcher, { stops.value })
    }

    @Test func itStopsTheRecordingWhenTheCallsHoldOnTheMicrophoneEnds() {
        let microphone = StubMicrophone(["company.thebrowser.dia"])
        let (watcher, stops) = watcher(microphone)
        let time = Timeline()
        watcher.step(at: time.at(0))
        watcher.step(at: time.at(20))
        microphone.holders = []
        watcher.step(at: time.at(25))
        #expect(stops() == 0)
        watcher.step(at: time.at(60))
        #expect(stops() == 1)
    }

    /// The property that makes this safe to leave switched on. A note taken at a desk
    /// with no call anywhere near it is not touched, however long it runs.
    @Test func itNeverStopsARecordingWhenNoCallWasEverHeard() {
        let (watcher, stops) = watcher(StubMicrophone([]))
        let time = Timeline()
        for second in stride(from: 0, through: 7200, by: 5) { watcher.step(at: time.at(second)) }
        #expect(stops() == 0)
    }

    @Test func itStopsTheRecordingOnlyOnce() {
        let microphone = StubMicrophone(["company.thebrowser.dia"])
        let (watcher, stops) = watcher(microphone)
        let time = Timeline()
        watcher.step(at: time.at(0))
        watcher.step(at: time.at(20))
        microphone.holders = []
        for second in stride(from: 25, through: 600, by: 5) { watcher.step(at: time.at(second)) }
        #expect(stops() == 1)
    }

    /// The loop itself, rather than the stepping a test drives. Without this the watcher
    /// could be correct and never actually look.
    @Test func itLooksOnItsOwnWhileRunning() async throws {
        let microphone = StubMicrophone(["company.thebrowser.dia"])
        let stops = Counter()
        let watcher = MeetingEndWatcher(
            sensor: microphone,
            detector: MeetingEndDetector(
                arming: .milliseconds(20), settling: .milliseconds(20)),
            polling: .milliseconds(2))
        watcher.onEnd = { stops.bump() }
        watcher.start()
        #expect(await eventually { watcher.state == .inACall })
        #expect(stops.value == 0, "a call still holding the microphone was stopped")
        microphone.holders = []
        #expect(await eventually { stops.value == 1 })
    }

    /// Deciding is the end of the job. An hour of polling CoreAudio after the meeting is
    /// over is battery spent on a question already answered.
    @Test func itLooksNoMoreOnceTheCallHasEnded() async throws {
        let microphone = StubMicrophone(["company.thebrowser.dia"])
        let watcher = MeetingEndWatcher(
            sensor: microphone,
            detector: MeetingEndDetector(
                arming: .milliseconds(20), settling: .milliseconds(20)),
            polling: .milliseconds(2))
        var stopped = false
        watcher.onEnd = { stopped = true }
        watcher.start()
        // Waiting for the call to be recognised, not for a number of milliseconds. Taking
        // the microphone away before the detector has armed resets it, correctly, and then
        // nothing ever ends: that race is what made this test fail under a full suite.
        #expect(await eventually { watcher.state == .inACall })
        microphone.holders = []
        #expect(await eventually { stopped })
        let afterDeciding = microphone.reads
        try await Task.sleep(for: Self.longEnoughToHaveLooked)
        #expect(microphone.reads == afterDeciding)
    }

    /// Started twice, it has to be one watcher. Two loops is two readings every interval
    /// and a task that outlives the recording it belongs to, because only the newer one
    /// is held on to and only the newer one can be cancelled.
    @Test func itKeepsOneLoopWhenStartedTwice() async throws {
        let microphone = StubMicrophone(["company.thebrowser.dia"])
        let stops = Counter()
        let watcher = MeetingEndWatcher(
            sensor: microphone,
            detector: MeetingEndDetector(
                arming: .milliseconds(20), settling: .milliseconds(20)),
            polling: .milliseconds(2))
        watcher.onEnd = { stops.bump() }
        watcher.start()
        watcher.start()
        #expect(await eventually { watcher.state == .inACall })
        watcher.stop()
        let afterStopping = microphone.reads
        microphone.holders = []
        try await Task.sleep(for: Self.longEnoughToHaveLooked)
        #expect(microphone.reads == afterStopping,
                "a loop outlived the watcher that was stopped")
        #expect(stops.value == 0)
    }

    @Test func itLooksNoMoreOnceItHasBeenStopped() async throws {
        let microphone = StubMicrophone(["company.thebrowser.dia"])
        let stops = Counter()
        let watcher = MeetingEndWatcher(
            sensor: microphone,
            detector: MeetingEndDetector(
                arming: .milliseconds(20), settling: .milliseconds(20)),
            polling: .milliseconds(2))
        watcher.onEnd = { stops.bump() }
        watcher.start()
        #expect(await eventually { watcher.state == .inACall })
        watcher.stop()
        microphone.holders = []
        try await Task.sleep(for: Self.longEnoughToHaveLooked)
        #expect(stops.value == 0)
    }
}

@MainActor
private final class Counter {
    private(set) var value = 0
    func bump() { value += 1 }
}
