import AVFoundation
import CoreAudio
import FluidAudio
import Foundation
import MurmurCore

/// Records what the machine is playing, for meeting notes.
///
/// Uses a CoreAudio process tap rather than ScreenCaptureKit. Both can capture system
/// audio on this OS, but measured on this machine ScreenCaptureKit is refused outright
/// without Screen Recording permission, which is a broad grant for an app that only wants
/// sound. `AudioHardwareCreateProcessTap` needs no permission prompt at all, and a tap
/// plus a private aggregate device delivers real samples (verified: 285,696 frames,
/// peak 1.57, against a silent baseline of exactly 0).
public actor SystemAudioRecorder {
    /// The rate Parakeet requires.
    private static let targetSampleRate = 16_000

    private enum State: Sendable { case idle, running, stopping }

    /// Both of these are *system-wide* CoreAudio objects, not process-local ones. A leaked
    /// aggregate device outlives the app and shows up in the user's sound settings, so
    /// every exit path destroys them. This is the same lesson `MicRecorder` learned about
    /// holding an `AVAudioEngine`, with worse consequences for getting it wrong.
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioDeviceID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    private let converter = AudioConverter(sampleRate: Double(SystemAudioRecorder.targetSampleRate))
    private var captured: [Float] = []
    private var state: State = .idle
    private var continuation: AsyncStream<[Float]>.Continuation?
    private var drainTask: Task<Void, Never>?

    public init() {}

    /// True while a recording is open. Mirrors `MicRecorder.holdsInputDevice`.
    public var isRecording: Bool { state == .running }

    public func start(onLevel: @escaping @Sendable (Float) -> Void) async throws {
        guard state == .idle else {
            throw MurmurError.captureFailed(reason: "still finishing the previous recording")
        }
        state = .running
        captured.removeAll(keepingCapacity: true)

        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.name = "Murmur note capture"
        description.isPrivate = true
        // Never mute what we are recording: the user is listening to this meeting.
        description.muteBehavior = .unmuted

        var newTap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(description, &newTap) == noErr else {
            state = .idle
            throw MurmurError.captureFailed(reason: "could not tap the system audio")
        }
        tap = newTap

        guard let tapUID = Self.stringProperty(tap, kAudioTapPropertyUID),
              let outputUID = Self.stringProperty(Self.defaultOutputDevice(), kAudioDevicePropertyDeviceUID)
        else {
            teardown()
            throw MurmurError.captureFailed(reason: "could not identify the output device")
        }

        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Murmur Note Capture",
            kAudioAggregateDeviceUIDKey: "com.isaacwinters.murmur.capture.\(UUID().uuidString)",
            // Private, so it never appears in the user's Sound settings.
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: tapUID,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        var newAggregate = AudioDeviceID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(settings as CFDictionary, &newAggregate) == noErr else {
            teardown()
            throw MurmurError.captureFailed(reason: "could not open the capture device")
        }
        aggregate = newAggregate

        guard let format = Self.tapFormat(tap) else {
            teardown()
            throw MurmurError.captureFailed(reason: "could not read the capture format")
        }

        // Same ordering guarantee as MicRecorder: a FIFO stream with one serial consumer,
        // so buffers cannot arrive out of order or land after the final read.
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        self.continuation = continuation

        let converter = self.converter
        var newProcID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&newProcID, aggregate, nil) { _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let mono = Self.downmix(buffers, format: format, converter: converter) else { return }
            onLevel(AudioLevelMeter.level(of: mono))
            continuation.yield(mono)
        }
        guard status == noErr, let newProcID else {
            teardown()
            throw MurmurError.captureFailed(reason: "could not start capturing")
        }
        procID = newProcID

        drainTask = Task { [weak self] in
            for await chunk in stream { await self?.accept(chunk) }
        }

        guard AudioDeviceStart(aggregate, newProcID) == noErr else {
            teardown()
            throw MurmurError.captureFailed(reason: "could not start the capture device")
        }
    }

    private func accept(_ chunk: [Float]) { captured.append(contentsOf: chunk) }

    public func stop() async -> AudioSamples {
        guard state == .running else {
            return AudioSamples(values: [], sampleRate: Self.targetSampleRate)
        }
        state = .stopping

        if let procID { AudioDeviceStop(aggregate, procID) }

        // Drain before reading, so the end of the meeting is not lost.
        continuation?.finish()
        await drainTask?.value
        drainTask = nil
        continuation = nil

        teardown()

        let samples = captured
        state = .idle
        return AudioSamples(values: samples, sampleRate: Self.targetSampleRate)
    }

    /// Releases every system-wide object this recorder created.
    private func teardown() {
        if let procID { AudioDeviceDestroyIOProcID(aggregate, procID) }
        procID = nil
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        aggregate = AudioDeviceID(kAudioObjectUnknown)
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        tap = AudioObjectID(kAudioObjectUnknown)
        if state != .stopping { state = .idle }
    }

    // MARK: - CoreAudio plumbing

    private nonisolated static func downmix(
        _ buffers: UnsafeMutableAudioBufferListPointer,
        format: AudioStreamBasicDescription,
        converter: AudioConverter
    ) -> [Float]? {
        guard let source = AVAudioFormat(streamDescription: withUnsafePointer(to: format) { $0 }),
              let first = buffers.first, let data = first.mData
        else { return nil }
        let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            / max(Int(first.mNumberChannels), 1)
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(frames))
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        if let dest = buffer.floatChannelData {
            let channels = Int(first.mNumberChannels)
            let src = data.assumingMemoryBound(to: Float.self)
            // Interleaved in, planar out.
            for channel in 0..<min(channels, Int(source.channelCount)) {
                for frame in 0..<frames { dest[channel][frame] = src[frame * channels + channel] }
            }
        }
        return try? converter.resampleBuffer(buffer)
    }

    private nonisolated static func tapFormat(_ tap: AudioObjectID) -> AudioStreamBasicDescription? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr
        else { return nil }
        return format
    }

    private nonisolated static func defaultOutputDevice() -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return id
    }

    private nonisolated static func stringProperty(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector
    ) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr,
              let value
        else { return nil }
        return value.takeRetainedValue() as String
    }
}
