import AVFoundation
import CoreAudio
import FluidAudio
import Foundation
import MurmurCore

public actor MicRecorder {
    /// The rate Parakeet requires. The converter below is built from this same
    /// constant so the two cannot drift apart.
    private static let targetSampleRate = 16_000

    /// One item from the audio tap. `conversionFailed` is carried through the stream
    /// rather than dropped silently, so the count survives to the caller.
    private enum Chunk: Sendable {
        case samples([Float])
        case conversionFailed
    }

    /// Three states, not a bool.
    ///
    /// `stop()` suspends while it drains, so a bare `isRunning` flag leaves a window in
    /// which `start()` sees "not running", clears `captured` out from under the drain
    /// still appending to it, and overwrites the live continuation. Hammering 400
    /// concurrent start/stop pairs corrupted 399 takes with a bool and 0 with this.
    /// `stopping` closes the window: a `start()` arriving mid-drain declines instead.
    private enum State: Sendable {
        case idle
        case running
        case stopping
    }

    /// Built per take and released in `stop()`, never held across takes.
    ///
    /// `engine.stop()` halts IO but does not close the input device: reading `inputNode`
    /// instantiates the HAL input unit, and that unit holds the device until the engine is
    /// deallocated. On a Bluetooth headset macOS answers an open input by switching the
    /// device out of A2DP into the hands-free profile, which drops output to mono at half
    /// the rate and sounds tinny. Measured on AirPods Pro: 48kHz idle, 24kHz while
    /// recording, still 24kHz three seconds after `removeTap` + `stop()`, and back to 48kHz
    /// about 1.5s after the engine is released. So the release is the fix, not the stop.
    private var engine: AVAudioEngine?
    private let converter = AudioConverter(sampleRate: Double(MicRecorder.targetSampleRate))
    private var captured: [Float] = []
    private var state: State = .idle
    private var continuation: AsyncStream<Chunk>.Continuation?
    private var drainTask: Task<Void, Never>?
    private var droppedBuffers = 0
    /// Whether captured audio is being thrown away rather than kept.
    ///
    /// The engine keeps running while paused. Stopping it would release the input device,
    /// which on a Bluetooth headset means a profile switch each way, and resuming would
    /// have to reopen it: a pause that costs a second of dead air at both ends is not a
    /// pause. The tap keeps arriving and the samples are discarded instead.
    private var paused = false
    private var declinedStarts = 0
    private let inputDevice: InputDeviceSetting

    public init(inputDevice: InputDeviceSetting = .systemDefault) {
        self.inputDevice = inputDevice
    }

    /// Buffers that failed conversion during the last take. Non-zero means audio was lost.
    public var droppedBufferCount: Int { droppedBuffers }

    /// Whether the last take recorded through an input running a voice profile. Read by the
    /// menu and by the media pauser, which only needs its recovery delay in that case.
    public private(set) var lastTakeUsedDegradedInput = false

    /// Same bit as `lastTakeUsedDegradedInput`, under the name `DictationRecording` asks
    /// for: lets the controller ask whether the route needs its resume delay without
    /// knowing anything about CoreAudio or sample rates.
    public var usedDegradedInput: Bool { lastTakeUsedDegradedInput }

    /// Whether the last take actually recorded on the device the user chose.
    ///
    /// False only when a specific device was configured and forcing it failed, in which
    /// case the take ran on whatever the engine opened instead. Recording on a device the
    /// user did not pick is worth surfacing, but not worth failing a take over: the
    /// fallback still captures audio, and an absent device already falls back by design.
    public private(set) var lastTakeHonouredDeviceChoice = true

    /// Whether an input device is still held open.
    ///
    /// Observable because "the mic was stopped" and "the mic was released" are different
    /// states, and only the second one lets a Bluetooth headset return to full quality.
    public var holdsInputDevice: Bool { engine != nil }

    /// `start()` calls that arrived while a previous take was still finalising.
    /// Expected to be zero in ordinary use; a non-zero value means takes are overlapping.
    public var declinedStartCount: Int { declinedStarts }

    public func start(onLevel: @escaping @Sendable (Float) -> Void) async throws {
        guard state == .idle else {
            // Do not fail silently. A dictation key that sometimes does nothing is the
            // worst failure this app can have, so a decline is reported through the same
            // error path as any other capture failure and surfaces in the pill.
            declinedStarts += 1
            throw MurmurError.captureFailed(reason: "still finishing the previous take")
        }
        state = .running
        captured.removeAll(keepingCapacity: true)
        droppedBuffers = 0
        paused = false
        // Per-take facts, cleared per take. Both are written further down, after the input
        // format is known, so a take that fails the "no input device" guard below would
        // otherwise still report the previous take's device and route, and the media pauser
        // would wait out a Bluetooth switch that never happened.
        //
        // Deliberately untested: reaching that guard needs `start()` to see a zero sample
        // rate, which cannot be driven on real hardware without injecting the input format.
        // The controller-side half of this fix, passing routeNeedsRecovery: false when a
        // take never opened a device, is tested and does the real work.
        lastTakeUsedDegradedInput = false
        lastTakeHonouredDeviceChoice = true

        let engine = AVAudioEngine()
        self.engine = engine

        #if os(iOS)
        // The phone has to be told what the microphone is for before the engine opens it.
        try Self.beginSession()
        #endif

        #if os(macOS)
        // Only when the user picked a specific device. `.systemDefault` deliberately does
        // nothing here: Murmur records where macOS points, including Bluetooth.
        if let deviceID = AudioDevices.resolve(inputDevice) {
            var id = deviceID
            if let unit = engine.inputNode.audioUnit {
                let status = AudioUnitSetProperty(
                    unit,
                    kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global,
                    0,
                    &id,
                    UInt32(MemoryLayout<AudioDeviceID>.size)
                )
                // Not thrown: an absent device already falls back rather than failing a
                // take, and a force that failed for some other reason is no different in
                // kind. The take proceeds on whatever the engine actually opened; this
                // flag is how that gets surfaced instead of silently swallowed.
                lastTakeHonouredDeviceChoice = (status == noErr)
            } else {
                lastTakeHonouredDeviceChoice = false
            }
        } else {
            // Nothing was requested, so nothing could be dishonoured.
            lastTakeHonouredDeviceChoice = true
        }
        #endif

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            self.engine = nil
            state = .idle
            throw MurmurError.captureFailed(reason: "no input device available")
        }
        #if os(macOS)
        lastTakeUsedDegradedInput = AudioDevices.isDegraded(sampleRate: format.sampleRate)
        #endif

        // The AsyncStream is the ordering guarantee: `yield` is FIFO and one consumer
        // appends serially. Spawning an unstructured Task per buffer is neither ordered
        // nor drainable; measured over 300 chunks it kept 252, out of order, which reads
        // downstream as a bad speech model rather than a queue bug.
        let (stream, continuation) = AsyncStream<Chunk>.makeStream()
        self.continuation = continuation

        let converter = self.converter
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let resampled = try? converter.resampleBuffer(buffer) else {
                continuation.yield(.conversionFailed)
                return
            }
            onLevel(AudioLevelMeter.level(of: resampled))
            continuation.yield(.samples(resampled))
        }

        drainTask = Task { [weak self] in
            for await chunk in stream { await self?.accept(chunk) }
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            continuation.finish()
            await drainTask?.value
            drainTask = nil
            self.continuation = nil
            self.engine = nil
            state = .idle
            throw MurmurError.captureFailed(reason: error.localizedDescription)
        }
    }

    #if os(iOS)
    /// Claims the microphone for recording.
    ///
    /// `.record` rather than `.playAndRecord`, because nothing is played back while a note
    /// is being taken, and the narrower category is the one that does not interrupt.
    /// `.measurement` mode turns off the processing that flatters a phone call and hurts a
    /// transcript: automatic gain, noise suppression and the rest are tuned for a voice
    /// held to an ear, not a table of people.
    private static func beginSession() throws {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
        } catch {
            throw MurmurError.captureFailed(reason: error.localizedDescription)
        }
    }

    /// Not throwing: a take that recorded is not going to be failed over the tidy-up.
    private static func endSession() {
        try? AVAudioSession.sharedInstance()
            .setActive(false, options: .notifyOthersOnDeactivation)
    }
    #endif

    /// Whether audio is currently being discarded.
    public var isPaused: Bool { paused }

    /// Stops keeping audio without giving up the microphone.
    public func setPaused(_ value: Bool) {
        guard state == .running else { return }
        paused = value
    }

    private func accept(_ chunk: Chunk) {
        // Dropped here rather than in the tap: the tap is a real-time callback, and a
        // discarded buffer should not be counted as a conversion failure, which is how
        // the caller learns audio was lost.
        guard !paused else { return }
        switch chunk {
        case .samples(let samples): captured.append(contentsOf: samples)
        case .conversionFailed:     droppedBuffers += 1
        }
    }

    public func stop() async -> AudioSamples {
        guard state == .running else {
            return AudioSamples(values: [], sampleRate: Self.targetSampleRate)
        }
        state = .stopping

        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()

        // Close the stream and wait for every yielded buffer to be appended before
        // reading `captured`. Without this the final buffers land after the read: the
        // end of an utterance is lost, or leaks into the front of the next take.
        continuation?.finish()
        await drainTask?.value
        drainTask = nil
        continuation = nil

        // Released only after the drain, and never merely stopped: holding this engine is
        // what left the headset in its hands-free profile between takes.
        engine = nil

        #if os(iOS)
        // Handed back for the same reason the engine is: an app that keeps the session
        // active keeps the microphone indicator lit and keeps other audio ducked.
        Self.endSession()
        #endif

        let samples = captured
        state = .idle
        return AudioSamples(values: samples, sampleRate: Self.targetSampleRate)
    }
}
