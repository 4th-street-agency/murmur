import Foundation
import MurmurCore

/// Watches a running recording for the end of the call it belongs to, and says when.
///
/// The decision is `MeetingEndDetector`'s and the reading is `MicrophoneSensing`'s. What
/// is here is the looking: how often, and what gets written down about it.
///
/// Logging is not incidental. This stops a recording that cannot be restarted from where
/// it left off, on a signal that has not yet been watched through a real meeting, so the
/// first calls it runs through have to leave behind enough to say whether it read them
/// right: what held the microphone, when it armed, and how long the hold had been gone
/// when it decided. Every reading is not logged, because an hour of five-second samples
/// is seven hundred lines nobody will read; every change is.
@MainActor
public final class MeetingEndWatcher {
    /// Called when the call has ended. Set by the owner before starting.
    public var onEnd: (@MainActor () -> Void)?

    /// Where the decision has got to.
    ///
    /// `.watching` means no call has been seen, so nothing could be stopped yet;
    /// `.inACall` means one has, and this recording is now being watched for its end.
    public var state: MeetingEndDetector.State { detector.state }

    private let sensor: any MicrophoneSensing
    private let polling: Duration
    private var detector: MeetingEndDetector
    private var loop: Task<Void, Never>?
    private var lastReading: MicrophoneHolders?
    private var armed = false
    private var ended = false

    public init(
        sensor: any MicrophoneSensing = CoreAudioMicrophoneSensor(),
        detector: MeetingEndDetector = MeetingEndDetector(),
        polling: Duration = .seconds(5)
    ) {
        self.sensor = sensor
        self.detector = detector
        self.polling = polling
    }

    /// Begins looking. Five seconds apart by default: the decision already has to survive
    /// a settle period measured in tens of seconds, so looking any harder than this buys
    /// nothing and spends battery for an hour at a time.
    public func start() {
        guard loop == nil else { return }
        Log.event("meeting.watch.start", [
            "arming": "\(detector.arming)",
            "settling": "\(detector.settling)",
        ])
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.step(at: ContinuousClock.now)
                try? await Task.sleep(for: self?.polling ?? .seconds(5))
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }

    /// One reading, and what it leaves the detector thinking.
    ///
    /// Internal and taking its own time so a test can walk a whole meeting through it
    /// without waiting for one.
    @discardableResult
    func step(at now: ContinuousClock.Instant) -> MeetingEndDetector.State {
        let reading = sensor.microphoneHolders()
        if reading != lastReading {
            lastReading = reading
            Log.event("meeting.watch.microphone", [
                "holders": reading.named.sorted().joined(separator: ",").ifEmpty("-"),
                "unnamed": "\(reading.unnamed)",
            ])
        }

        let state = detector.observe(holders: reading.named, at: now)
        if state == .inACall, !armed {
            armed = true
            Log.event("meeting.watch.armed", [
                "call": detector.callHolders.sorted().joined(separator: ","),
            ])
        }
        guard state == .ended, !ended else { return state }
        ended = true

        Log.event("meeting.watch.ended", [
            "call": detector.callHolders.sorted().joined(separator: ","),
            "settled": "\(detector.settling)",
        ])
        stop()
        onEnd?()
        return state
    }
}

extension String {
    /// A placeholder when there is nothing to say, so a log line never reads as truncated.
    fileprivate func ifEmpty(_ substitute: String) -> String {
        isEmpty ? substitute : self
    }
}
