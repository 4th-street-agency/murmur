import Foundation
import MurmurCore

/// Loads and saves the settings document.
///
/// Writes atomically through a temporary file and a rename, so a crash mid-write cannot
/// leave an unreadable file. An unreadable file falls back to defaults rather than refusing
/// to launch, and is preserved alongside rather than destroyed, because it holds vocabulary
/// and snippets the user typed by hand.
@MainActor
public final class SettingsStore {
    public static let legacyPausesMediaKey = "pausesMediaDuringDictation"

    private let directory: URL
    private let defaults: UserDefaults

    public init(
        directory: URL = SettingsStore.defaultDirectory,
        defaults: UserDefaults = .standard
    ) {
        self.directory = directory
        self.defaults = defaults
    }

    public static var defaultDirectory: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Murmur", isDirectory: true)
    }

    private var file: URL { directory.appendingPathComponent("settings.json") }

    /// Where the document lives. The app offers this in its menu, so the settings are
    /// editable by hand without a settings window.
    public var fileURL: URL { file }

    /// Whether a document has been written yet.
    ///
    /// Checked before `load()`, which writes during migration and would otherwise make
    /// every launch look like a first launch's opposite.
    public var hasStoredSettings: Bool {
        FileManager.default.fileExists(atPath: file.path)
    }

    public func load() -> MurmurSettings {
        var settings = loadFromDisk() ?? MurmurSettings()

        // One-time migration. `bool(forKey:)` cannot tell "off" from "never set", so the
        // presence of the object is what decides.
        if let legacy = defaults.object(forKey: Self.legacyPausesMediaKey) as? Bool {
            settings.pausesMediaDuringDictation = legacy
            defaults.removeObject(forKey: Self.legacyPausesMediaKey)
            try? save(settings)
        }
        return settings
    }

    private func loadFromDisk() -> MurmurSettings? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        do {
            return try JSONDecoder().decode(MurmurSettings.self, from: data)
        } catch {
            // Keep what could not be read. Throwing it away would delete hand-typed
            // vocabulary with no way to get it back — and that includes a copy preserved
            // by an earlier corruption, which an unconditional remove would have clobbered
            // on the second failure.
            try? FileManager.default.moveItem(at: file, to: freePreservedURL())
            return nil
        }
    }

    /// `settings.json.invalid`, or the first numbered variant that does not exist yet.
    private func freePreservedURL() -> URL {
        let base = file.appendingPathExtension("invalid")
        guard FileManager.default.fileExists(atPath: base.path) else { return base }
        for n in 2...100 {
            let candidate = file.appendingPathExtension("invalid-\(n)")
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return file.appendingPathExtension("invalid-\(UUID().uuidString)")
    }

    public func save(_ settings: MurmurSettings) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: file, options: .atomic)
    }
}
