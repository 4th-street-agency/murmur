import Foundation
import HotkeyEngine

public struct DictationSettings: Sendable, Equatable {
    public var key: HotkeyKey
    public var blockedBundleIDs: Set<String>
    public var vaultRoot: URL
    public var settledDisplaySeconds: TimeInterval

    public static let defaultVaultRoot = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Documents/Murmur")

    public init(
        key: HotkeyKey = .default,
        blockedBundleIDs: Set<String> = [],
        vaultRoot: URL = DictationSettings.defaultVaultRoot,
        settledDisplaySeconds: TimeInterval = 2.5
    ) {
        self.key = key
        self.blockedBundleIDs = blockedBundleIDs
        self.vaultRoot = vaultRoot
        self.settledDisplaySeconds = settledDisplaySeconds
    }
}
