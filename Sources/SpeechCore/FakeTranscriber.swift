import Foundation
import MurmurCore

public struct FakeTranscriber: Transcriber {
    private let text: String
    private let confidence: Float
    private let failure: MurmurError?

    public init(text: String = "", confidence: Float = 1.0) {
        self.text = text
        self.confidence = confidence
        self.failure = nil
    }

    public init(failure: MurmurError) {
        self.text = ""
        self.confidence = 0
        self.failure = failure
    }

    public func transcribe(_ samples: AudioSamples) async throws -> Transcription {
        guard !samples.isEmpty else {
            throw MurmurError.transcriptionFailed(reason: "no audio captured")
        }
        if let failure { throw failure }
        return Transcription(text: text, confidence: confidence)
    }
}
