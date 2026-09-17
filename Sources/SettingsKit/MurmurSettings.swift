import Foundation
import MurmurCore
import Refinery

public struct MurmurSettings: Codable, Sendable, Equatable {
    public var pausesMediaDuringDictation: Bool
    public var inputDevice: InputDeviceSetting
    public var refinery: RefinerySettings
    /// Where takes and notes are written. Nil means the default folder, so a user who has
    /// never chosen one still gets a vault, and moving it later is a single value.
    public var vaultRoot: URL?
    /// Mix this Mac's microphone into note recordings, so a meeting captures both sides.
    public var recordsMicrophoneInNotes: Bool

    public init(
        pausesMediaDuringDictation: Bool = true,
        inputDevice: InputDeviceSetting = .systemDefault,
        refinery: RefinerySettings = RefinerySettings(),
        vaultRoot: URL? = nil,
        recordsMicrophoneInNotes: Bool = true
    ) {
        self.pausesMediaDuringDictation = pausesMediaDuringDictation
        self.inputDevice = inputDevice
        self.refinery = refinery
        self.vaultRoot = vaultRoot
        self.recordsMicrophoneInNotes = recordsMicrophoneInNotes
    }
}
