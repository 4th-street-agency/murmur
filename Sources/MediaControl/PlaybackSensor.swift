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
        AudioProcesses.bundleIDs(where: kAudioProcessPropertyIsRunningOutput)
            .subtracting(ignored)
    }
}
