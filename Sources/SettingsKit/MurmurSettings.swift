import Foundation
import MurmurCore
import Refinery

public struct MurmurSettings: Codable, Sendable, Equatable {
    public var pausesMediaDuringDictation: Bool
    /// Whether the dictation key is watched at all.
    ///
    /// On by default, because dictation is what the app is for. Off means the keyboard tap
    /// is torn down rather than kept and ignored, so the key goes back to whatever macOS
    /// does with it and Murmur is not sitting in the event stream for a feature nobody
    /// asked it to run.
    public var dictationEnabled: Bool
    /// Put every take on the clipboard as well as typing it.
    ///
    /// On by default. Typing works by posting key presses, and with no field focused they
    /// land nowhere while looking like success, so without this the words were lost. The
    /// cost is that a dictation replaces whatever was on the clipboard, which is why it is
    /// a switch.
    public var copiesDictationToClipboard: Bool
    public var inputDevice: InputDeviceSetting
    public var refinery: RefinerySettings
    /// Where takes and notes are written. Nil means the default folder, so a user who has
    /// never chosen one still gets a vault, and moving it later is a single value.
    public var vaultRoot: URL?
    /// Mix this Mac's microphone into note recordings, so a meeting captures both sides.
    public var recordsMicrophoneInNotes: Bool
    /// Stop a meeting note's recording by itself once the call it belongs to has ended.
    ///
    /// On by default, because the problem it solves happens every time: a recording
    /// started for a meeting runs on until somebody remembers it. It only ever acts on a
    /// note started from the calendar, and only after it has watched a call hold the
    /// microphone, so a note taken nowhere near a call is never touched.
    public var stopsRecordingWhenMeetingEnds: Bool
    /// Whether the user has been through setup. False on a fresh install.
    public var hasCompletedSetup: Bool
    /// Starting shapes for a note, editable by the user.
    public var noteTemplates: [NoteTemplate]
    /// What the app knows about each vault folder beyond its existence.
    ///
    /// Optional because the synthesised decoder demands every non-optional key, and a
    /// settings file written before folders existed has none. Decoding that file would
    /// throw, and an unreadable settings file falls back to defaults, which would quietly
    /// reset every preference the user had set. Read it through `folders`.
    public var noteFolders: [NoteFolder]?
    /// Which calendars are worth reminding about, or nil for all of them.
    ///
    /// Optional for the same reason `noteFolders` is: the synthesised decoder demands
    /// every non-optional key, and a settings file written before this existed has none.
    /// Nil also carries meaning, "never chosen", which is different from choosing none.
    /// Hand each dictated take to Apple's on-device model to be tidied before it is typed.
    ///
    /// Optional so an older settings file still decodes. Nil means off: dictation's
    /// promise is that the words appear quickly, and a model pass is a second of latency
    /// the user should opt into rather than inherit.
    public var cleansDictationWithModel: Bool?
    public var meetingCalendarIDs: [String]?
    public var remindsBeforeMeetings: Bool
    public var reminderMinutesBefore: Int
    /// The agent endpoint, if one has been set up in the cloud, and the token it wants.
    ///
    /// Kept here so Settings can hand over one URL that works rather than three things to
    /// assemble. Optional because most installs have no cloud endpoint at all.
    public var mcpEndpoint: String?
    public var mcpToken: String?
    /// Keep the vault in step with its git remote, so notes reach the cloud and agent
    /// edits come back.
    public var syncsVaultWithGit: Bool?

    /// Start Murmur when the Mac starts. Reconciled with the system at every launch, so
    /// the stored answer stays the one that matters even if registration failed once.
    public var launchesAtLogin: Bool

    public init(
        pausesMediaDuringDictation: Bool = true,
        dictationEnabled: Bool = true,
        copiesDictationToClipboard: Bool = true,
        inputDevice: InputDeviceSetting = .systemDefault,
        refinery: RefinerySettings = RefinerySettings(),
        vaultRoot: URL? = nil,
        recordsMicrophoneInNotes: Bool = true,
        stopsRecordingWhenMeetingEnds: Bool = true,
        hasCompletedSetup: Bool = false,
        noteTemplates: [NoteTemplate] = NoteTemplate.defaults,
        noteFolders: [NoteFolder]? = nil,
        cleansDictationWithModel: Bool? = nil,
        meetingCalendarIDs: [String]? = nil,
        remindsBeforeMeetings: Bool = true,
        reminderMinutesBefore: Int = 5,
        launchesAtLogin: Bool = false,
        mcpEndpoint: String? = nil,
        mcpToken: String? = nil,
        syncsVaultWithGit: Bool? = nil
    ) {
        self.pausesMediaDuringDictation = pausesMediaDuringDictation
        self.dictationEnabled = dictationEnabled
        self.copiesDictationToClipboard = copiesDictationToClipboard
        self.inputDevice = inputDevice
        self.refinery = refinery
        self.vaultRoot = vaultRoot
        self.recordsMicrophoneInNotes = recordsMicrophoneInNotes
        self.stopsRecordingWhenMeetingEnds = stopsRecordingWhenMeetingEnds
        self.hasCompletedSetup = hasCompletedSetup
        self.noteTemplates = noteTemplates
        self.noteFolders = noteFolders
        self.cleansDictationWithModel = cleansDictationWithModel
        self.meetingCalendarIDs = meetingCalendarIDs
        self.remindsBeforeMeetings = remindsBeforeMeetings
        self.reminderMinutesBefore = reminderMinutesBefore
        self.launchesAtLogin = launchesAtLogin
        self.mcpEndpoint = mcpEndpoint
        self.mcpToken = mcpToken
        self.syncsVaultWithGit = syncsVaultWithGit
    }

    /// Decodes a file written by any earlier version.
    ///
    /// Every absent key falls back to its default instead of throwing. This is not a
    /// nicety: `SettingsStore` treats an unreadable file as no file, moves it aside and
    /// hands back defaults, so one missing key used to cost the user their vault
    /// location, their vocabulary, their folders and their calendar choices. Adding a
    /// field to this type was a breaking change and nothing said so.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = MurmurSettings()
        self.init(
            pausesMediaDuringDictation: try container.decodeIfPresent(Bool.self, forKey: .pausesMediaDuringDictation) ?? defaults.pausesMediaDuringDictation,
            dictationEnabled: try container.decodeIfPresent(Bool.self, forKey: .dictationEnabled) ?? defaults.dictationEnabled,
            copiesDictationToClipboard: try container.decodeIfPresent(Bool.self, forKey: .copiesDictationToClipboard) ?? defaults.copiesDictationToClipboard,
            inputDevice: try container.decodeIfPresent(InputDeviceSetting.self, forKey: .inputDevice) ?? defaults.inputDevice,
            refinery: try container.decodeIfPresent(RefinerySettings.self, forKey: .refinery) ?? defaults.refinery,
            vaultRoot: try container.decodeIfPresent(URL.self, forKey: .vaultRoot) ?? defaults.vaultRoot,
            recordsMicrophoneInNotes: try container.decodeIfPresent(Bool.self, forKey: .recordsMicrophoneInNotes) ?? defaults.recordsMicrophoneInNotes,
            stopsRecordingWhenMeetingEnds: try container.decodeIfPresent(Bool.self, forKey: .stopsRecordingWhenMeetingEnds) ?? defaults.stopsRecordingWhenMeetingEnds,
            hasCompletedSetup: try container.decodeIfPresent(Bool.self, forKey: .hasCompletedSetup) ?? defaults.hasCompletedSetup,
            noteTemplates: try container.decodeIfPresent([NoteTemplate].self, forKey: .noteTemplates) ?? defaults.noteTemplates,
            noteFolders: try container.decodeIfPresent([NoteFolder].self, forKey: .noteFolders) ?? defaults.noteFolders,
            cleansDictationWithModel: try container.decodeIfPresent(Bool.self, forKey: .cleansDictationWithModel) ?? defaults.cleansDictationWithModel,
            meetingCalendarIDs: try container.decodeIfPresent([String].self, forKey: .meetingCalendarIDs) ?? defaults.meetingCalendarIDs,
            remindsBeforeMeetings: try container.decodeIfPresent(Bool.self, forKey: .remindsBeforeMeetings) ?? defaults.remindsBeforeMeetings,
            reminderMinutesBefore: try container.decodeIfPresent(Int.self, forKey: .reminderMinutesBefore) ?? defaults.reminderMinutesBefore,
            launchesAtLogin: try container.decodeIfPresent(Bool.self, forKey: .launchesAtLogin) ?? defaults.launchesAtLogin,
            mcpEndpoint: try container.decodeIfPresent(String.self, forKey: .mcpEndpoint),
            mcpToken: try container.decodeIfPresent(String.self, forKey: .mcpToken),
            syncsVaultWithGit: try container.decodeIfPresent(Bool.self, forKey: .syncsVaultWithGit)
        )
    }

    /// Folder details, with the absent case flattened away for callers.
    public var folders: [NoteFolder] {
        get { noteFolders ?? [] }
        set { noteFolders = newValue }
    }

    /// What is known about one folder, or a plain default when it was made in Finder.
    public func folder(named name: String) -> NoteFolder {
        folders.first { $0.name == name } ?? NoteFolder(name: name)
    }
}
