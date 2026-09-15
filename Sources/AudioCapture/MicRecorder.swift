import AVFoundation
import FluidAudio
import Foundation
import MurmurCore

public actor MicRecorder {
    private let engine = AVAudioEngine()
    private let converter = AudioConverter()
    private var captured: [Float] = []
    private var isRunning = false

    public init() {}

    public func start(onLevel: @escaping @Sendable (Float) -> Void) async throws {
        guard !isRunning else { return }
        captured.removeAll(keepingCapacity: true)

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            throw MurmurError.captureFailed(reason: "no input device available")
        }

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            let resampled = (try? self.converter.resampleBuffer(buffer)) ?? []
            onLevel(AudioLevelMeter.level(of: resampled))
            Task { await self.append(resampled) }
        }

        do {
            engine.prepare()
            try engine.start()
            isRunning = true
        } catch {
            input.removeTap(onBus: 0)
            throw MurmurError.captureFailed(reason: error.localizedDescription)
        }
    }

    private func append(_ samples: [Float]) {
        captured.append(contentsOf: samples)
    }

    public func stop() -> AudioSamples {
        guard isRunning else { return AudioSamples(values: [], sampleRate: 16_000) }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
        return AudioSamples(values: captured, sampleRate: 16_000)
    }
}
