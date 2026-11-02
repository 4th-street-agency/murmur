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
        try await Task.sleep(for: .milliseconds(60))
        #expect(stops.value == 0, "a call still holding the microphone was stopped")
        microphone.holders = []
        try await Task.sleep(for: .milliseconds(120))
        #expect(stops.value == 1)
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
        watcher.start()
        try await Task.sleep(for: .milliseconds(60))
        microphone.holders = []
        try await Task.sleep(for: .milliseconds(120))
        let afterDeciding = microphone.reads
        try await Task.sleep(for: .milliseconds(60))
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
        try await Task.sleep(for: .milliseconds(60))
        watcher.stop()
        microphone.holders = []
        try await Task.sleep(for: .milliseconds(120))
        #expect(stops.value == 0, "a loop outlived the watcher that was stopped")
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
        try await Task.sleep(for: .milliseconds(60))
        watcher.stop()
        microphone.holders = []
        try await Task.sleep(for: .milliseconds(120))
        #expect(stops.value == 0)
    }
}

@MainActor
private final class Counter {
    private(set) var value = 0
    func bump() { value += 1 }
}
