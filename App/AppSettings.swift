import AudioCapture
import Dictation
import Foundation
import MurmurCore
import Refinery
import SettingsKit
import SwiftUI

/// The settings document, as live state the whole window can read and edit.
///
/// Every change writes straight through to disk. There is no Save button anywhere in this
/// app: a settings window that can be closed with unsaved changes is a way to lose
/// hand-typed vocabulary, which is the one thing in here that cannot be recovered.
@MainActor
final class AppSettings: ObservableObject {
    @Published var document: MurmurSettings {
        didSet { try? store.save(document) }
    }

    private let store = SettingsStore()

    init() {
        document = SettingsStore().load()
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
