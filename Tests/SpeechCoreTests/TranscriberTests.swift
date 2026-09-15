import Foundation
import Testing
import MurmurCore
@testable import SpeechCore

@Test func fakeTranscriberReturnsItsConfiguredText() async throws {
    let subject = FakeTranscriber(text: "Ship it on Friday.", confidence: 0.91)
    let result = try await subject.transcribe(
        AudioSamples(values: Array(repeating: 0, count: 16_000), sampleRate: 16_000)
    )
    #expect(result.text == "Ship it on Friday.")
    #expect(result.confidence == 0.91)
}

@Test func transcribingEmptyAudioThrowsRatherThanReturningEmptyText() async throws {
    let subject = FakeTranscriber(text: "unused", confidence: 1.0)
    await #expect(throws: MurmurError.self) {
        _ = try await subject.transcribe(AudioSamples(values: [], sampleRate: 16_000))
    }
}

@Test func fakeTranscriberCanBeToldToFail() async throws {
    let subject = FakeTranscriber(failure: .transcriptionFailed(reason: "models missing"))
    await #expect(throws: MurmurError.transcriptionFailed(reason: "models missing")) {
        _ = try await subject.transcribe(
            AudioSamples(values: Array(repeating: 0, count: 16_000), sampleRate: 16_000)
        )
    }
}
