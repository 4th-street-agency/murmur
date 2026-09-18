import Foundation
import Testing
@testable import AudioCapture

/// These run against the real machine's audio, so they assert invariants rather than
/// particular values, except the one that matters: audible output must produce non-silent
/// samples, and silence must not.
///
/// The one test that needs real sound speaks out loud through the speakers, which is
/// startling when it fires during an ordinary `swift test` and indistinguishable from the
/// app itself having made the noise. It is therefore opt-in:
///
///     MURMUR_AUDIO_TESTS=1 swift test --filter SystemAudioRecorderTests
struct SystemAudioRecorderTests {
    static var audibleTestsEnabled: Bool {
        ProcessInfo.processInfo.environment["MURMUR_AUDIO_TESTS"] == "1"
    }

    private func speak(_ text: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = [text]
        try? process.run()
    }

    @Test func aFreshRecorderIsNotRecording() async {
        #expect(await SystemAudioRecorder().isRecording == false)
    }

    @Test(.enabled(if: SystemAudioRecorderTests.audibleTestsEnabled))
    func itCapturesAudibleSystemAudio() async throws {
        let recorder = SystemAudioRecorder()
        try await recorder.start { _ in }
        #expect(await recorder.isRecording)

        speak("testing one two three four five six seven eight")
        try await Task.sleep(for: .seconds(3))

        let samples = await recorder.stop()
        let peak = samples.values.reduce(Float(0)) { max($0, abs($1)) }
        #expect(!samples.values.isEmpty, "no frames arrived at all")
        #expect(peak > 0.0001, "captured only silence while audio was playing, peak \(peak)")
        #expect(await recorder.isRecording == false)
    }

    /// The tap and the aggregate device are system-wide objects. Leaking one outlives the
    /// app and shows up in the user's sound settings.
    @Test func itReleasesTheCaptureDeviceAfterStopping() async throws {
        let recorder = SystemAudioRecorder()
        try await recorder.start { _ in }
        _ = await recorder.stop()
        // A second cycle can only succeed if the first fully released.
        try await recorder.start { _ in }
        _ = await recorder.stop()
        #expect(await recorder.isRecording == false)
    }
}
