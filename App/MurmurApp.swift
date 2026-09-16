import AppKit
import AudioCapture
import Dictation
import HotkeyEngine
import MurmurUI
import SpeechCore
import SwiftUI
import TextInjection
import Vault

@main
struct MurmurApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("Murmur", systemImage: "waveform") {
            Text("Hold \(DictationSettings().key.displayName) to dictate")
            Divider()
            Button("Grant Accessibility…") {
                EventTapHotkeySource.requestAccessibilityPermission()
            }
            Button("Open vault folder") {
                NSWorkspace.shared.open(DictationSettings.defaultVaultRoot)
            }
            Divider()
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var hotkeySource: EventTapHotkeySource?
    private var controller: DictationController?
    private let settings = DictationSettings()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard EventTapHotkeySource.hasAccessibilityPermission else {
            EventTapHotkeySource.requestAccessibilityPermission()
            return
        }

        let transcriber = ParakeetTranscriber(version: .englishOnly)
        let blocked = settings.blockedBundleIDs

        let controller = DictationController(
            transcriber: transcriber,
            recorder: MicRecorder(),
            injector: CGEventInjector(),
            writer: VaultWriter(root: settings.vaultRoot),
            pill: PillPanel(),
            contextProvider: { CGEventInjector.currentContext(blockedBundleIDs: blocked) },
            appNameProvider: {
                NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
            },
            settledDisplaySeconds: settings.settledDisplaySeconds
        )
        self.controller = controller

        // Pay the model load cost now, so the first take is not slow.
        Task { try? await transcriber.prewarm() }

        let source = EventTapHotkeySource(key: settings.key) { action in
            Task { @MainActor in await controller.handle(action) }
        }
        try? source.start()
        hotkeySource = source
    }
}
