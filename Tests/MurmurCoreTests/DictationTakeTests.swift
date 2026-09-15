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

// The two below exercise the `sampleRate > 0` guard itself. Without them the guard is
// untested: the empty-samples case above returns 0 whether or not the guard exists,
// so deleting the guard would leave every test passing while NaN and Inf reach
// Tasks 6, 7, 10 and 12.

@Test func aZeroSampleRateYieldsZeroDurationRatherThanNaN() {
    let samples = AudioSamples(values: [1, 2, 3], sampleRate: 0)
    #expect(samples.duration == 0)
    #expect(!samples.duration.isNaN)
}

@Test func aNegativeSampleRateYieldsZeroDurationRatherThanANegativeOne() {
    let samples = AudioSamples(values: [1, 2, 3], sampleRate: -16_000)
    #expect(samples.duration == 0)
    #expect(samples.duration >= 0)
}
