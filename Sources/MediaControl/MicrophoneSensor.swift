import CoreAudio
import Foundation

/// Who is holding the microphone open, as one reading.
public struct MicrophoneHolders: Sendable, Equatable {
    /// Processes CoreAudio could name, with Murmur's own hold already taken out.
    public let named: Set<String>
    /// How many holders CoreAudio could not name.
    ///
    /// Carried rather than discarded. If a real call turns out to hold the microphone
    /// through a process with no bundle identifier, this feature will quietly never arm,
    /// and this count is the only thing that would say so.
    public let unnamed: Int

    public init(named: Set<String>, unnamed: Int = 0) {
        self.named = named
        self.unnamed = unnamed
    }
}

/// Which processes other than this one are holding the microphone open.
public protocol MicrophoneSensing: Sendable {
    func microphoneHolders() -> MicrophoneHolders
}

/// Reads the input side of the per-process audio state CoreAudio publishes.
///
/// The mirror of `CoreAudioPlaybackSensor`, and chosen for the same reasons: the API is
/// public, needs no entitlement and asks the user for no permission of its own, which
/// matters because this reads while a recording is already running and a second prompt
/// mid-meeting would be worse than the problem.
///
/// Note that this says a process has the microphone *open*, not that anybody is speaking.
/// That is the point. A call holds the microphone through every silence in it, so a lull
/// in the conversation reads exactly like the middle of a call, which is what it is.
public struct CoreAudioMicrophoneSensor: MicrophoneSensing {
    /// What holds the microphone because Murmur is recording, rather than because a call
    /// is happening.
    ///
    /// Murmur's own bundle first and foremost: this sensor is read while Murmur has the
    /// microphone open, so without this the detector would arm on Murmur's own recording
    /// and then sit waiting for Murmur to let go in order to decide that Murmur should
    /// let go. Apple's speech processes are here for the same reason they are on the
    /// output side, where one of them was caught making a silent Mac look like it was
    /// playing music.
    public static let partOfCapturing: Set<String> = [
        "com.apple.CoreSpeech",
        "com.apple.SpeechRecognitionCore",
        "com.apple.siri.media-indexer",
        "com.apple.audio.AudioComponentRegistrar",
    ]

    /// Internal rather than private so a test can check what ended up in it. The list is
    /// assembled from three sources and dropping one of them is invisible from outside.
    let ignored: Set<String>

    public init(ignoring: Set<String> = []) {
        self.ignored = ignoring
            .union(Self.partOfCapturing)
            // Named as well as read from `Bundle.main`, so the guarantee holds wherever
            // this type is constructed: a test runner and a copy of the app launched from
            // somewhere unexpected both report a different main bundle.
            .union(["com.isaacwinters.murmur"])
            .union([Bundle.main.bundleIdentifier].compactMap { $0 })
    }

    public func microphoneHolders() -> MicrophoneHolders {
        holders(among: AudioProcesses.bundleIDs(where: kAudioProcessPropertyIsRunningInput))
    }

    /// Which of the processes CoreAudio reported count as somebody else's call.
    ///
    /// Separate from the CoreAudio read so the filtering can be tested, which is the part
    /// with a decision in it. A holder with no bundle identifier is counted but not
    /// reported: one that cannot be named cannot be reasoned about, and arming on one
    /// would mean a recording stopped by something nobody can point at.
    func holders(among reported: Set<String>) -> MicrophoneHolders {
        MicrophoneHolders(
            named: reported.subtracting(ignored).filter { !$0.isEmpty },
            unnamed: reported.filter(\.isEmpty).count)
    }
}
