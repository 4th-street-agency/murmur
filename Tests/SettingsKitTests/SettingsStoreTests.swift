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

    /// A private defaults domain per test. `load()` migrates and then calls removeObject
    /// on whatever domain it is given, so a test using .standard both reads machine state
    /// and destroys a real preference.
    private func isolatedDefaults() -> UserDefaults {
        UserDefaults(suiteName: "murmur-test-\(UUID().uuidString)")!
    }

    @Test func itRoundTripsEverySetting() throws {
        let dir = tempDirectory()
        let defaults = isolatedDefaults()
        let store = SettingsStore(directory: dir, defaults: defaults)
        var settings = MurmurSettings()
        settings.pausesMediaDuringDictation = false
        settings.inputDevice = .specific(uid: "BuiltInMicrophoneDevice")
        settings.refinery.vocabulary = [VocabularyEntry(spoken: "murmur", written: "Murmur")]
        settings.refinery.appliesInverseTextNormalization = true

        try store.save(settings)
        #expect(SettingsStore(directory: dir, defaults: defaults).load() == settings)
    }

    @Test func itReturnsDefaultsWhenNoFileExists() {
        let defaults = isolatedDefaults()
        #expect(SettingsStore(directory: tempDirectory(), defaults: defaults).load() == MurmurSettings())
    }

    /// A corrupt file must not stop the app launching, and must not be thrown away either:
    /// it holds vocabulary the user typed.
    @Test func itFallsBackToDefaultsAndPreservesACorruptFile() throws {
        let dir = tempDirectory()
        let defaults = isolatedDefaults()
        let file = dir.appendingPathComponent("settings.json")
        try "{ this is not json".write(to: file, atomically: true, encoding: .utf8)

        let store = SettingsStore(directory: dir, defaults: defaults)
        #expect(store.load() == MurmurSettings())

        let preserved = dir.appendingPathComponent("settings.json.invalid")
        #expect(FileManager.default.fileExists(atPath: preserved.path),
                "the unreadable file must be kept, not silently destroyed")
    }

    /// A second corruption must not destroy the copy kept from the first. That copy may
    /// hold hand-typed vocabulary that exists nowhere else, which is the only reason this
    /// preservation path exists.
    @Test func itKeepsEveryCorruptFileNotJustTheLatest() throws {
        let dir = tempDirectory()
        let defaults = isolatedDefaults()
        let file = dir.appendingPathComponent("settings.json")

        try "{ first corruption".write(to: file, atomically: true, encoding: .utf8)
        _ = SettingsStore(directory: dir, defaults: defaults).load()

        try "{ second corruption".write(to: file, atomically: true, encoding: .utf8)
        _ = SettingsStore(directory: dir, defaults: defaults).load()

        let first = try String(contentsOf: dir.appendingPathComponent("settings.json.invalid"),
                               encoding: .utf8)
        let second = try String(contentsOf: dir.appendingPathComponent("settings.json.invalid-2"),
                                encoding: .utf8)
        #expect(first == "{ first corruption", "the first preserved file must survive")
        #expect(second == "{ second corruption")
    }

    /// The preference the user already set in Plan 1 must survive the move to this store.
    @Test func itMigratesThePauseMediaPreferenceFromUserDefaults() {
        let dir = tempDirectory()
        let defaults = isolatedDefaults()
        defaults.set(false, forKey: SettingsStore.legacyPausesMediaKey)

        let store = SettingsStore(directory: dir, defaults: defaults)
        #expect(store.load().pausesMediaDuringDictation == false,
                "a preference set before this store existed must not silently revert")
        #expect(defaults.object(forKey: SettingsStore.legacyPausesMediaKey) == nil,
                "the old key is removed so it cannot override a later change")
    }

    @Test func itDoesNotMigrateWhenTheOldKeyWasNeverSet() {
        let defaults = isolatedDefaults()
        let store = SettingsStore(directory: tempDirectory(), defaults: defaults)
        #expect(store.load().pausesMediaDuringDictation == true, "the default is on")
    }

    /// Migrating once must not keep re-applying. A later change the user makes has to
    /// survive the next load, rather than being reverted to the migrated value.
    @Test func aChangeMadeAfterMigrationSurvivesTheNextLoad() throws {
        let dir = tempDirectory()
        let defaults = isolatedDefaults()
        defaults.set(false, forKey: SettingsStore.legacyPausesMediaKey)

        let store = SettingsStore(directory: dir, defaults: defaults)
        #expect(store.load().pausesMediaDuringDictation == false)

        var changed = MurmurSettings()
        changed.pausesMediaDuringDictation = true
        try store.save(changed)

        #expect(SettingsStore(directory: dir, defaults: defaults)
                    .load().pausesMediaDuringDictation == true,
                "the migrated value must not come back and overwrite a later change")
    }

    @Test func itOverwritesCleanlyOnRepeatedSaves() throws {
        let dir = tempDirectory()
        let defaults = isolatedDefaults()
        let store = SettingsStore(directory: dir, defaults: defaults)
        for count in 1...3 {
            var s = MurmurSettings()
            s.refinery.fillers = Array(repeating: "um", count: count)
            try store.save(s)
            #expect(SettingsStore(directory: dir, defaults: defaults).load().refinery.fillers.count == count)
        }
    }
}
