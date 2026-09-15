import AVFoundation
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

    private let engine = AVAudioEngine()
    private let converter = AudioConverter(sampleRate: Double(MicRecorder.targetSampleRate))
    private var captured: [Float] = []
    private var isRunning = false
    private var continuation: AsyncStream<Chunk>.Continuation?
    private var drainTask: Task<Void, Never>?
    private var droppedBuffers = 0

    public init() {}

    /// Buffers that failed conversion during the last take. Non-zero means audio was lost.
    public var droppedBufferCount: Int { droppedBuffers }

    public func start(onLevel: @escaping @Sendable (Float) -> Void) async throws {
        guard !isRunning else { return }
        captured.removeAll(keepingCapacity: true)
        droppedBuffers = 0

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            throw MurmurError.captureFailed(reason: "no input device available")
        }

        // The AsyncStream is the ordering guarantee: `yield` is FIFO and one consumer
        // appends serially. The previous design spawned an unstructured Task per buffer,
        // which is neither ordered nor drainable. Measured over 300 chunks it kept 252,
        // out of order, which reads downstream as a bad speech model rather than a queue bug.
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
            isRunning = true
        } catch {
            input.removeTap(onBus: 0)
            continuation.finish()
            await drainTask?.value
            drainTask = nil
            self.continuation = nil
            throw MurmurError.captureFailed(reason: error.localizedDescription)
        }
    }

    private func accept(_ chunk: Chunk) {
        switch chunk {
        case .samples(let s):    captured.append(contentsOf: s)
        case .conversionFailed:  droppedBuffers += 1
        }
    }

    public func stop() async -> AudioSamples {
        guard isRunning else {
            return AudioSamples(values: [], sampleRate: Self.targetSampleRate)
        }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false

        // Close the stream and wait for every yielded buffer to be appended before
        // reading `captured`. Without this the final buffers land after the read: the
        // end of an utterance is lost, or leaks into the front of the next take.
        continuation?.finish()
        await drainTask?.value
        drainTask = nil
        continuation = nil

        return AudioSamples(values: captured, sampleRate: Self.targetSampleRate)
    }
}
