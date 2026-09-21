import Foundation
import Testing
@testable import AudioCapture

/// Pausing is about what is kept, not about what the microphone is doing. These cover the
/// part that does not need a device: the state machine around it.
@Test func aRecorderStartsUnpaused() async {
    let recorder = MicRecorder()
    #expect(await recorder.isPaused == false)
}

@Test func pausingIsIgnoredWhenNothingIsRecording() async {
    // Otherwise a pause left over from a previous take would silently discard the start
    // of the next one.
    let recorder = MicRecorder()
    await recorder.setPaused(true)
    #expect(await recorder.isPaused == false)
}

@Test func stoppingAnIdleRecorderStillYieldsNothing() async {
    let recorder = MicRecorder()
    let samples = await recorder.stop()
    #expect(samples.isEmpty)
}
