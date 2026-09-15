import Foundation
import Testing
import MurmurCore
import FluidAudio
@testable import SpeechCore

@Test(.disabled(if: ProcessInfo.processInfo.environment["MURMUR_SKIP_MODEL_TESTS"] != nil))
func parakeetTranscribesTheFixtureRecognisably() async throws {
    let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/hello.wav")

    let values = try AudioConverter().resampleAudioFile(fixture)
    let subject = ParakeetTranscriber(version: .englishOnly)
    let result = try await subject.transcribe(AudioSamples(values: values, sampleRate: 16_000))

    let lowered = result.text.lowercased()
    #expect(lowered.contains("launch"))
    #expect(lowered.contains("pricing page"))
    #expect(result.confidence > 0.5)
}
