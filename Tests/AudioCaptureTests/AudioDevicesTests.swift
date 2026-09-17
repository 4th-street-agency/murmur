import MurmurCore
import Testing
@testable import AudioCapture

struct AudioDevicesTests {
    @Test func itListsAtLeastOneInputDevice() {
        // Every Mac this ships to has a built-in microphone.
        #expect(!AudioDevices.inputs().isEmpty)
    }

    @Test func everyListedDeviceHasAUidAndAName() {
        for device in AudioDevices.inputs() {
            #expect(!device.uid.isEmpty)
            #expect(!device.name.isEmpty)
        }
    }

    /// systemDefault must never resolve to a specific device: that is the whole point of
    /// the setting. Murmur records where macOS points it.
    @Test func systemDefaultResolvesToNothingSpecific() {
        #expect(AudioDevices.resolve(.systemDefault) == nil)
    }

    @Test func aSpecificDeviceResolvesWhenItExists() throws {
        let devices = AudioDevices.inputs()
        let first = try #require(devices.first)
        #expect(AudioDevices.resolve(.specific(uid: first.uid)) == first.id)

        // Resolving the first device's uid alone cannot tell apart a correct lookup from
        // an implementation that ignores the uid and always returns the first device.
        // A second device is what makes that distinction possible; skip when this
        // machine doesn't have one rather than pinning its device count.
        guard devices.count > 1 else { return }
        let other = devices[1]
        #expect(AudioDevices.resolve(.specific(uid: other.uid)) == other.id)
    }

    /// An unplugged device must fall back rather than fail a take.
    @Test func anAbsentDeviceFallsBackToTheSystemDefault() {
        #expect(AudioDevices.resolve(.specific(uid: "no-such-device-uid")) == nil)
    }

    /// The signal behind the warning in the menu and in Settings: the hands-free profile
    /// runs at 24kHz or below, while A2DP and built-in inputs run at 44.1kHz or 48kHz.
    @Test func itFlagsALowRateInputAsDegraded() {
        #expect(AudioDevices.isDegraded(sampleRate: 16_000))
        #expect(AudioDevices.isDegraded(sampleRate: 24_000))
        #expect(!AudioDevices.isDegraded(sampleRate: 44_100))
        #expect(!AudioDevices.isDegraded(sampleRate: 48_000))
    }
}
