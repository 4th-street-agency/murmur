import Foundation
import Refinery
import Testing
@testable import SettingsKit

/// A settings file written by a version that did not have a field this one does.
///
/// This is not hypothetical. Every field ever added to these types arrived this way, and
/// a decode that fails takes the whole file with it: `SettingsStore` moves it aside and
/// the user comes back to defaults, having lost their vault location, their vocabulary,
/// their folders and their calendar choices.
@Test func settingsFromAnOlderVersionStillLoad() throws {
    let json = """
    {
      "hasCompletedSetup": true,
      "vaultRoot": "file:///Users/someone/vault/",
      "pausesMediaDuringDictation": true
    }
    """
    let settings = try JSONDecoder().decode(MurmurSettings.self, from: Data(json.utf8))
    #expect(settings.hasCompletedSetup)
    #expect(settings.pausesMediaDuringDictation)
    // Everything absent comes back as the default rather than taking the file down.
    #expect(settings.reminderMinutesBefore == MurmurSettings().reminderMinutesBefore)
}

@Test func anEmptyObjectLoadsAsDefaults() throws {
    let settings = try JSONDecoder().decode(MurmurSettings.self, from: Data("{}".utf8))
    #expect(settings == MurmurSettings())
}

@Test func refinerySettingsFromAnOlderVersionStillLoad() throws {
    let json = """
    { "removesFillers": false, "fillers": ["um"] }
    """
    let settings = try JSONDecoder().decode(RefinerySettings.self, from: Data(json.utf8))
    #expect(settings.removesFillers == false)
    #expect(settings.fillers == ["um"])
    #expect(settings.snippets.isEmpty)
}

@Test func whatIsWrittenCanBeReadBack() {
    // The other direction, so a round trip is not quietly lossy.
    var settings = MurmurSettings()
    settings.reminderMinutesBefore = 12
    settings.refinery.vocabulary = [VocabularyEntry(spoken: "murmur", written: "Murmur")]
    let data = try! JSONEncoder().encode(settings)
    #expect(try! JSONDecoder().decode(MurmurSettings.self, from: data) == settings)
}

@Test func aFileFromBeforeTheClipboardSwitchCopiesTakes() throws {
    // On for everyone upgrading, because losing words to an unfocused window is the
    // failure it exists for, and that happens before anyone thinks to look for a switch.
    let settings = try JSONDecoder().decode(
        MurmurSettings.self, from: Data(#"{ "dictationEnabled": true }"#.utf8))
    #expect(settings.copiesDictationToClipboard)
}

@Test func theClipboardSwitchSurvivesASaveAndLoad() throws {
    var settings = MurmurSettings()
    settings.copiesDictationToClipboard = false
    let decoded = try JSONDecoder().decode(
        MurmurSettings.self, from: JSONEncoder().encode(settings))
    #expect(decoded.copiesDictationToClipboard == false)
}
