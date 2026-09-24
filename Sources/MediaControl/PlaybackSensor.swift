import CoreAudio
import Foundation

/// Which processes are currently sending audio to an output device.
public protocol PlaybackSensing: Sendable {
    func bundleIDsPlayingOutput() -> Set<String>
}

/// Reads the per-process audio state that CoreAudio publishes.
///
/// Chosen after the two obvious alternatives were measured and rejected:
///
/// - `kAudioDevicePropertyDeviceIsRunningSomewhere` reads 1 on an idle AirPods output even
///   in total silence, so it would have reported "playing" essentially always. Since the
///   play/pause key is a toggle, that means starting music that nobody asked for.
/// - MediaRemote (`MRMediaRemoteGetNowPlayingApplicationIsPlaying`) still resolves on
///   macOS 26 but its callback never fires without a private entitlement.
///
/// This API is public, needs no entitlement and no user permission, and was verified to
/// track playback starting and stopping.
public struct CoreAudioPlaybackSensor: PlaybackSensing {
    /// Processes whose output is a notification chime rather than media worth pausing.
    ///
    /// Internal rather than private so a test can check what ended up in it. The list is
    /// assembled from three sources and dropping one of them is invisible from outside.
    let ignored: Set<String>

    /// What appears because we opened a microphone, rather than because anything is
    /// playing.
    ///
    /// `com.apple.CoreSpeech` is the one that was caught in the act: it starts when the
    /// input opens and CoreAudio reports it as sending output, so the pauser saw "media"
    /// on a silent Mac and sent the play/pause key, which starts music rather than
    /// stopping it. Holding the dictation key played music, every time.
    public static let partOfCapturing: Set<String> = [
        "com.apple.CoreSpeech",
        "com.apple.SpeechRecognitionCore",
        "com.apple.siri.media-indexer",
    ]

    public init(ignoring: Set<String> = []) {
        self.ignored = ignoring
            .union(["com.apple.PowerChime", "systemsoundserverd"])
            .union(Self.partOfCapturing)
            .union([Bundle.main.bundleIdentifier].compactMap { $0 })
    }

    public func bundleIDsPlayingOutput() -> Set<String> {
        Set(Self.processObjects().filter(Self.isRunningOutput).map(Self.bundleID))
            .subtracting(ignored)
    }

    private static func processObjects() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioObjectID>.size)
        else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr
        else { return [] }
        return ids
    }

    private static func isRunningOutput(_ object: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr
            && value != 0
    }

    private static func bundleID(_ object: AudioObjectID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        // CoreAudio hands back a +1 CFString here, so it is taken as an unmanaged
        // reference and released. Reading it into a `CFString?` compiles but forms a raw
        // pointer to a variable holding an object reference, which is not the contract.
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr,
              let value
        else { return "" }
        return value.takeRetainedValue() as String
    }
}
