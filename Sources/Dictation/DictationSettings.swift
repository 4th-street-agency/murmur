import Foundation
import HotkeyEngine

public struct DictationSettings: Sendable, Equatable {
    public var key: HotkeyKey
    public var blockedBundleIDs: Set<String>
    public var vaultRoot: URL
    public var settledDisplaySeconds: TimeInterval
    /// How long a pill stays when it holds the only copy of a take.
    ///
    /// Long enough to notice it and reach the copy button, short enough not to nag. An
    /// earlier version never hid these at all, reasoning that the words existed nowhere
    /// else. True, but it left the pill on screen indefinitely, which is its own problem.
    public var recoverableDisplaySeconds: TimeInterval
    /// Pause whatever is playing while a take is captured, then put it back.
    ///
    /// On by default: dictating over music is the case this exists for, and the pause is
    /// only ever sent when something is actually playing.
    public var pausesMediaDuringDictation: Bool

    /// Where the media-pause preference is persisted.
    public static let pausesMediaDefaultsKey = "pausesMediaDuringDictation"

    public static let defaultVaultRoot = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Documents/Murmur")

    public init(
        key: HotkeyKey = .default,
        blockedBundleIDs: Set<String> = [],
        vaultRoot: URL = DictationSettings.defaultVaultRoot,
        settledDisplaySeconds: TimeInterval = 2.5,
        recoverableDisplaySeconds: TimeInterval = 30,
        pausesMediaDuringDictation: Bool = true
    ) {
        self.key = key
        self.blockedBundleIDs = blockedBundleIDs
        self.vaultRoot = vaultRoot
        self.settledDisplaySeconds = settledDisplaySeconds
        self.recoverableDisplaySeconds = recoverableDisplaySeconds
        self.pausesMediaDuringDictation = pausesMediaDuringDictation
    }
}
