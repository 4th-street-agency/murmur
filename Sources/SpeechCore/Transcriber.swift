import Foundation
import MurmurCore

public struct Transcription: Sendable, Equatable {
    public let text: String
    public let confidence: Float

    public init(text: String, confidence: Float) {
        self.text = text
        self.confidence = confidence
    }
}

public protocol Transcriber: Sendable {
    func transcribe(_ samples: AudioSamples) async throws -> Transcription
}
