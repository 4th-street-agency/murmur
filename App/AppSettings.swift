import AudioCapture
import Dictation
import Foundation
import MurmurCore
import Refinery
import SettingsKit
import SwiftUI
import Vault

/// The settings document, as live state the whole window can read and edit.
///
/// Every change writes straight through to disk. There is no Save button anywhere in this
/// app: a settings window that can be closed with unsaved changes is a way to lose
/// hand-typed vocabulary, which is the one thing in here that cannot be recovered.
@MainActor
final class AppSettings: ObservableObject {
    @Published var document: MurmurSettings {
        didSet { Log.attempt("settings.save") { try store.save(document) } }
    }

    /// The note templates, read from the vault rather than from this document.
    ///
    /// They used to live in the settings file, which is under Application Support and so
    /// never reaches the phone. A template is Markdown with a name on it, so it belongs in
    /// the folder the two devices already share.
    @Published private(set) var templates: [NoteTemplate] = []

    private let store = SettingsStore()

    init() {
        document = SettingsStore().load()
        loadTemplates()
    }

    /// Reads the vault's templates, seeding it the first time from whatever was in the
    /// settings file, so a user's own edited list migrates instead of being replaced.
    func loadTemplates() {
        let store = TemplateStore(root: vaultRoot)
        let existing = document.noteTemplates
        Task {
            await Log.attempt("templates.seed") {
                try await store.seedIfMissing(
                    with: existing.isEmpty ? NoteTemplate.defaults : existing)
            }
            templates = await store.list()
        }
    }

    func saveTemplate(_ template: NoteTemplate) {
        let store = TemplateStore(root: vaultRoot)
        Task {
            await Log.attempt("template.save", ["name": template.name]) {
                try await store.save(template)
            }
            templates = await store.list()
        }
    }

    func deleteTemplate(_ template: NoteTemplate) {
        let store = TemplateStore(root: vaultRoot)
        Task {
            await Log.attempt("template.delete", ["name": template.name]) {
                try await store.delete(template)
            }
            templates = await store.list()
        }
    }

    var settingsFileURL: URL { store.fileURL }

    /// Where takes and notes are written.
    var vaultRoot: URL {
        get { document.vaultRoot ?? DictationSettings.defaultVaultRoot }
        set { document.vaultRoot = newValue }
    }

    /// Restarting is required because the dictation pipeline reads these once at launch.
    /// Saying so is better than letting a changed setting look like it did nothing.
    var needsRelaunchNotice: String {
        "Changes to the microphone and folder take effect when Murmur restarts."
    }
}
