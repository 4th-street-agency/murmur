import Foundation
import Testing
@testable import MurmurCore

@Test func audioSamplesComputesDurationFromSampleRate() {
    let samples = AudioSamples(values: Array(repeating: 0, count: 32_000), sampleRate: 16_000)
    #expect(samples.duration == 2.0)
}

@Test func emptyAudioSamplesHaveZeroDuration() {
    #expect(AudioSamples(values: [], sampleRate: 16_000).duration == 0)
}

@Test func dictationTakeDefaultsToNotInserted() {
    let take = DictationTake(
        startedAt: Date(timeIntervalSince1970: 0),
        text: "On my way.",
        appName: "Messages",
        appBundleID: "com.apple.MobileSMS",
        confidence: 0.94
    )
    #expect(take.wasInserted == false)
    #expect(take.text == "On my way.")
}
