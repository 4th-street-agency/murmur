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

    /// The in-flight or completed model load, memoised.
    ///
    /// Storing the `Task` rather than the `AsrManager` is what makes this safe.
    /// Swift actors are reentrant: they suspend at every `await` and let other calls
    /// in. A `var manager: AsrManager?` checked for nil before an `await` is therefore
    /// racy — concurrent callers all see nil and all start a load. Measured: eight
    /// concurrent calls produced eight loads of a 451 MB model. `prewarm()` at launch
    /// racing an early dictation take hits this exactly.
    ///
    /// Assigning `loadTask` happens with no `await` between the nil check and the
    /// store, so a second caller always finds the first caller's task and awaits it.
    private var loadTask: Task<AsrManager, Error>?

    public init(version: ParakeetVersion = .englishOnly) {
        self.version = version
    }

    /// Downloads and loads models. Call once at launch so the first take is not slow.
    public func prewarm() async throws {
        _ = try await loadedManager()
    }

    private func loadedManager() async throws -> AsrManager {
        if let existing = loadTask {
            do {
                return try await existing.value
            } catch {
                discard(existing)
                throw error
            }
        }

        let version = self.version
        let task = Task<AsrManager, Error> {
            do {
                let models = try await AsrModels.downloadAndLoad(version: version.fluid)
                let created = AsrManager(config: .default)
                try await created.loadModels(models)
                return created
            } catch {
                throw MurmurError.transcriptionFailed(
                    reason: "could not load speech models: \(error.localizedDescription)"
                )
            }
        }
        loadTask = task

        do {
            return try await task.value
        } catch {
            discard(task)
            throw error
        }
    }

    /// Forgets a failed load so the next caller can retry, but only if no one has
    /// since stored a newer attempt.
    ///
    /// The identity check is not decoration. Several callers can be awaiting the same
    /// failing task. They resume independently, and the actor can admit a fresh caller
    /// between those resumptions. Clearing unconditionally would let a late resumer
    /// wipe that newer caller's in-flight load, causing a redundant one. `Task`
    /// conforms to `Equatable`, so comparing identity is enough.
    private func discard(_ failed: Task<AsrManager, Error>) {
        if loadTask == failed { loadTask = nil }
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
