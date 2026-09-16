import Foundation
import MurmurCore
import Refinery
import Testing
@testable import SettingsKit

@MainActor
struct SettingsStoreTests {
    private func tempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("murmur-settings-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func itRoundTripsEverySetting() throws {
        let dir = tempDirectory()
        let store = SettingsStore(directory: dir)
        var settings = MurmurSettings()
        settings.pausesMediaDuringDictation = false
        settings.inputDevice = .specific(uid: "BuiltInMicrophoneDevice")
        settings.refinery.vocabulary = [VocabularyEntry(spoken: "murmur", written: "Murmur")]
        settings.refinery.appliesInverseTextNormalization = true

        try store.save(settings)
        #expect(SettingsStore(directory: dir).load() == settings)
    }

    @Test func itReturnsDefaultsWhenNoFileExists() {
        #expect(SettingsStore(directory: tempDirectory()).load() == MurmurSettings())
    }

    /// A corrupt file must not stop the app launching, and must not be thrown away either:
    /// it holds vocabulary the user typed.
    @Test func itFallsBackToDefaultsAndPreservesACorruptFile() throws {
        let dir = tempDirectory()
        let file = dir.appendingPathComponent("settings.json")
        try "{ this is not json".write(to: file, atomically: true, encoding: .utf8)

        let store = SettingsStore(directory: dir)
        #expect(store.load() == MurmurSettings())

        let preserved = dir.appendingPathComponent("settings.json.invalid")
        #expect(FileManager.default.fileExists(atPath: preserved.path),
                "the unreadable file must be kept, not silently destroyed")
    }

    /// The preference the user already set in Plan 1 must survive the move to this store.
    @Test func itMigratesThePauseMediaPreferenceFromUserDefaults() {
        let dir = tempDirectory()
        let defaults = UserDefaults(suiteName: "murmur-migration-\(UUID().uuidString)")!
        defaults.set(false, forKey: SettingsStore.legacyPausesMediaKey)

        let store = SettingsStore(directory: dir, defaults: defaults)
        #expect(store.load().pausesMediaDuringDictation == false,
                "a preference set before this store existed must not silently revert")
        #expect(defaults.object(forKey: SettingsStore.legacyPausesMediaKey) == nil,
                "the old key is removed so it cannot override a later change")
    }

    @Test func itDoesNotMigrateWhenTheOldKeyWasNeverSet() {
        let defaults = UserDefaults(suiteName: "murmur-nomigration-\(UUID().uuidString)")!
        let store = SettingsStore(directory: tempDirectory(), defaults: defaults)
        #expect(store.load().pausesMediaDuringDictation == true, "the default is on")
    }

    @Test func itOverwritesCleanlyOnRepeatedSaves() throws {
        let dir = tempDirectory()
        let store = SettingsStore(directory: dir)
        for count in 1...3 {
            var s = MurmurSettings()
            s.refinery.fillers = Array(repeating: "um", count: count)
            try store.save(s)
            #expect(SettingsStore(directory: dir).load().refinery.fillers.count == count)
        }
    }
}
