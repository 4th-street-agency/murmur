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
            Text(delegate.status)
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
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    private var hotkeySource: EventTapHotkeySource?
    private var controller: DictationController?
    private var permissionPoll: Timer?
    private let settings = DictationSettings()

    /// What the menu bar says about itself. A dictation app that silently does nothing is
    /// indistinguishable from a broken one, so the menu always states the real situation.
    @Published private(set) var status = "Starting…"

    func applicationDidFinishLaunching(_ notification: Notification) {
        start()
    }

    private func start() {
        guard EventTapHotkeySource.hasAccessibilityPermission else {
            status = "Waiting for Accessibility permission"
            EventTapHotkeySource.requestAccessibilityPermission()
            // Poll rather than requiring a relaunch. Previously the app returned here and
            // nothing ever observed the grant, so granting permission left it permanently
            // dead with the menu still claiming the hotkey worked.
            permissionPoll?.invalidate()
            permissionPoll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
                guard EventTapHotkeySource.hasAccessibilityPermission else { return }
                timer.invalidate()
                Task { @MainActor in self.start() }
            }
            return
        }
        permissionPoll?.invalidate()
        permissionPoll = nil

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
        do {
            try source.start()
            hotkeySource = source
            status = "Hold \(settings.key.displayName) to dictate"
        } catch {
            // The tap's error explains why it could not be created. Swallowing it leaves a
            // silently dead app, which is the worst failure this product has.
            status = "Dictation unavailable: \(error.localizedDescription)"
        }
    }
}
