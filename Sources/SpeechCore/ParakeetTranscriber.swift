import Foundation
import FluidAudio
import MurmurCore

public enum ParakeetVersion: Sendable {
    case englishOnly      // AsrModelVersion.v2, better English recall
    case multilingual     // AsrModelVersion.v3, 25 European languages

    var fluid: AsrModelVersion {
        switch self {
        case .englishOnly:  return .v2
        case .multilingual: return .v3
        }
    }
}

public actor ParakeetTranscriber: Transcriber {
    private let version: ParakeetVersion
    private var manager: AsrManager?

    public init(version: ParakeetVersion = .englishOnly) {
        self.version = version
    }

    /// Downloads and loads models. Call once at launch so the first take is not slow.
    public func prewarm() async throws {
        _ = try await loadedManager()
    }

    private func loadedManager() async throws -> AsrManager {
        if let manager { return manager }
        do {
            let models = try await AsrModels.downloadAndLoad(version: version.fluid)
            let created = AsrManager(config: .default)
            try await created.loadModels(models)
            manager = created
            return created
        } catch {
            throw MurmurError.transcriptionFailed(
                reason: "could not load speech models: \(error.localizedDescription)"
            )
        }
    }

    public func transcribe(_ samples: AudioSamples) async throws -> Transcription {
        guard !samples.isEmpty else {
            throw MurmurError.transcriptionFailed(reason: "no audio captured")
        }
        let manager = try await loadedManager()
        do {
            var state = try TdtDecoderState()
            let result = try await manager.transcribe(samples.values, decoderState: &state)
            return Transcription(
                text: result.text.trimmingCharacters(in: .whitespacesAndNewlines),
                confidence: result.confidence
            )
        } catch let error as MurmurError {
            throw error
        } catch {
            throw MurmurError.transcriptionFailed(reason: error.localizedDescription)
        }
    }
}
