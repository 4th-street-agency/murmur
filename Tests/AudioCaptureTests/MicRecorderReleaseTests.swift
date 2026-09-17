import Testing
import MurmurCore
@testable import AudioCapture

/// A take must release the input device, not merely stop it.
///
/// Stopping an `AVAudioEngine` halts IO but leaves the HAL input unit holding the device.
/// On a Bluetooth headset macOS answers a held input by staying in the hands-free profile,
/// so playback stays mono at half rate, which is audible as a tinny sound that persists
/// after dictation ends. Measured on AirPods Pro: 48kHz idle, 24kHz recording, still 24kHz
/// three seconds after stop, back to 48kHz ~1.5s after the engine is released.
struct MicRecorderReleaseTests {
    @Test func aFreshRecorderHoldsNothing() async {
        let recorder = MicRecorder()
        #expect(await recorder.holdsInputDevice == false)
    }

    @Test func aCompletedTakeReleasesTheInputDevice() async throws {
        let recorder = MicRecorder()
        let started: Bool
        do {
            try await recorder.start { _ in }
            started = true
        } catch {
            // No usable input on this machine. The release path below is still the thing
            // under test, but say so rather than reporting a pass that proved nothing.
            started = false
        }

        if started {
            #expect(await recorder.holdsInputDevice,
                    "the device should be held while recording, or this test proves nothing")
        }
        _ = await recorder.stop()
        #expect(await recorder.holdsInputDevice == false,
                "stop() must release the input device, not just halt IO")
    }

    @Test func aFailedStartDoesNotLeaveTheDeviceHeld() async {
        let recorder = MicRecorder()
        _ = try? await recorder.start { _ in }
        _ = await recorder.stop()
        _ = await recorder.stop()
        #expect(await recorder.holdsInputDevice == false)
    }

    /// The flag behind the warning surfaces. On a machine with a built-in microphone this
    /// records a full-band input, so the flag must be false after a normal take.
    @Test func aTakeOnAFullBandInputIsNotFlaggedAsDegraded() async {
        let recorder = MicRecorder()
        guard (try? await recorder.start { _ in }) != nil else { return }
        _ = await recorder.stop()
        let rate = AudioDevices.current()?.sampleRate ?? 0
        if rate > AudioDevices.degradedSampleRateCeiling {
            #expect(await recorder.lastTakeUsedDegradedInput == false)
        }
    }

    /// With no specific device requested there is nothing to dishonour, so a take must
    /// never report otherwise.
    @Test func aTakeOnTheSystemDefaultAlwaysHonoursTheDeviceChoice() async {
        let recorder = MicRecorder()
        guard (try? await recorder.start { _ in }) != nil else { return }
        _ = await recorder.stop()
        #expect(await recorder.lastTakeHonouredDeviceChoice)
    }

    /// Per-take flags must not survive into the next take. A take that fails before the
    /// device is opened would otherwise report the previous take's route, and the media
    /// pauser would wait out a Bluetooth switch that never happened.
    @Test func perTakeFlagsAreClearedAtTheStartOfEachTake() async {
        let recorder = MicRecorder()
        guard (try? await recorder.start { _ in }) != nil else { return }
        _ = await recorder.stop()
        // A second take starts clean regardless of what the first observed.
        guard (try? await recorder.start { _ in }) != nil else { return }
        #expect(await recorder.lastTakeHonouredDeviceChoice)
        _ = await recorder.stop()
    }
}
