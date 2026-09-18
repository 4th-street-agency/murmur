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
    /// Whether the user has been through setup. False on a fresh install.
    public var hasCompletedSetup: Bool
    /// Starting shapes for a note, editable by the user.
    public var noteTemplates: [NoteTemplate]
    public var remindsBeforeMeetings: Bool
    public var reminderMinutesBefore: Int
    /// Start Murmur when the Mac starts. Reconciled with the system at every launch, so
    /// the stored answer stays the one that matters even if registration failed once.
    public var launchesAtLogin: Bool

    public init(
        pausesMediaDuringDictation: Bool = true,
        inputDevice: InputDeviceSetting = .systemDefault,
        refinery: RefinerySettings = RefinerySettings(),
        vaultRoot: URL? = nil,
        recordsMicrophoneInNotes: Bool = true,
        hasCompletedSetup: Bool = false,
        noteTemplates: [NoteTemplate] = NoteTemplate.defaults,
        remindsBeforeMeetings: Bool = true,
        reminderMinutesBefore: Int = 5,
        launchesAtLogin: Bool = false
    ) {
        self.pausesMediaDuringDictation = pausesMediaDuringDictation
        self.inputDevice = inputDevice
        self.refinery = refinery
        self.vaultRoot = vaultRoot
        self.recordsMicrophoneInNotes = recordsMicrophoneInNotes
        self.hasCompletedSetup = hasCompletedSetup
        self.noteTemplates = noteTemplates
        self.remindsBeforeMeetings = remindsBeforeMeetings
        self.reminderMinutesBefore = reminderMinutesBefore
        self.launchesAtLogin = launchesAtLogin
    }
}
