import Foundation
import Testing
@testable import MediaControl

@Suite("Reading who is holding the microphone")
struct MicrophoneSensorTests {
    /// Murmur holds the microphone itself while it records, which is the whole situation
    /// this sensor is read in. Reporting that hold would mean the detector arms on
    /// Murmur's own recording and then waits for Murmur to stop in order to decide that
    /// Murmur should stop.
    @Test func itIgnoresMurmurAndWhatMurmursOwnRecordingBringsWithIt() {
        let ignored = CoreAudioMicrophoneSensor().ignored
        for process in CoreAudioMicrophoneSensor.partOfCapturing {
            #expect(ignored.contains(process), "\(process) would read as somebody else's call")
        }
        #expect(ignored.contains("com.isaacwinters.murmur"))
    }

    @Test func itDropsWhateverItWasToldToIgnore() {
        let sensor = CoreAudioMicrophoneSensor(ignoring: ["us.zoom.xos"])
        #expect(sensor.holders(among: ["us.zoom.xos", "company.thebrowser.dia"]).named
            == ["company.thebrowser.dia"])
    }

    /// CoreAudio reports some processes with no bundle identifier at all. A holder that
    /// cannot be named cannot be reasoned about, and arming on one would mean a recording
    /// stopped by something nobody can point at. Left out, the detector simply never arms
    /// and the log says how many were seen, which is a miss anyone can find rather than a
    /// wrong stop nobody can explain.
    @Test func itDropsAHolderItCannotName() {
        let sensor = CoreAudioMicrophoneSensor(ignoring: [])
        let holders = sensor.holders(among: ["", "company.thebrowser.dia"])
        #expect(holders.named == ["company.thebrowser.dia"])
        #expect(holders.unnamed == 1)
    }

    /// The CoreAudio path itself, on this machine. It asks for no permission and should
    /// never report Murmur, whatever happens to be running.
    @Test func itReadsThisMacWithoutReportingMurmur() {
        let holders = CoreAudioMicrophoneSensor().microphoneHolders()
        #expect(!holders.named.contains("com.isaacwinters.murmur"))
        #expect(!holders.named.contains(""))
    }
}
