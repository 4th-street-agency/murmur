import AppKit
import AudioCapture
import CalendarKit
import Dictation
import HotkeyEngine
import Intelligence
import MediaControl
import MurmurCore
import MurmurUI
import Refinery
import SettingsKit
import SpeechCore
import SwiftUI
import UserNotifications
import TextInjection
import Vault

// The snapshot renderer compiles every view in this folder into its own executable, so it
// can draw the app's screens offscreen without launching Murmur. It has its own `main`.
#if !SNAPSHOTS
@main
#endif
struct MurmurApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var settings = AppSettings()

    var body: some Scene {
        Window("Murmur", id: MurmurApp.mainWindowID) {
            MainWindow(settings: settings, delegate: delegate)
        }
        .defaultSize(width: 1040, height: 660)
        // Murmur starts in the menu bar with no window.
        //
        // Dictation is run by the app delegate and has never needed the window, but the
        // window opened itself at every launch, which with launch-at-login meant a window
        // in your face every morning for a feature that works without one. Open it from
        // the menu bar, from Cmd-N, or by clicking the Dock icon.
        .defaultLaunchBehavior(.suppressed)
        // Suppressing the launch is not enough on its own. macOS restores whichever
        // windows were open when the app last quit, so the moment you opened the window
        // once it came back at every launch afterwards, which is the behaviour this was
        // meant to remove. Measured: a fresh install opened none, the same install after
        // one window had been opened brought it back.
        .restorationBehavior(.disabled)
        .commands {
            // Posted rather than called: a command lives on the scene, and the notetaker's
            // model belongs to the window's view tree, which a scene cannot reach into.
            // The same route a meeting reminder already takes to get to a note.
            CommandGroup(replacing: .newItem) { NewNoteCommand(delegate: delegate) }
        }
        MenuBarExtra("Murmur", systemImage: "waveform") {
            MenuContent(delegate: delegate)
        }
    }

    static let mainWindowID = "murmur-main"
}

/// Cmd-N, as a view so it can reach `openWindow`.
///
/// Suppressing the window at launch means the scene may not exist yet, and a notification
/// posted at a scene nobody has built reaches nothing: Cmd-N did nothing at all on a fresh
/// launch. `openWindow` builds it, and only then is there something listening.
private struct NewNoteCommand: View {
    @ObservedObject var delegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("New Note") {
            openWindow(id: MurmurApp.mainWindowID)
            delegate.showMainWindow()
            // After the window, so the notetaker exists to hear it. A run loop turn is
            // enough for the scene to mount.
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .newBlankNoteRequested, object: nil)
            }
        }
        .keyboardShortcut("n", modifiers: .command)
    }
}

extension Notification.Name {
    /// Cmd-N, from anywhere in the app. Blank on purpose: the New note menu is where a
    /// shape is chosen, and a shortcut that opened a menu would not be a shortcut.
    static let newBlankNoteRequested = Notification.Name("murmur.newBlankNoteRequested")
    /// Asked for from inside a pane that has found something only settings can fix.
    static let settingsRequested = Notification.Name("murmur.settingsRequested")
    /// Clicking the Dock icon when no window has ever been built.
    static let openMainWindowRequested = Notification.Name("murmur.openMainWindowRequested")
}

/// The menu's contents, as a View holding the delegate with `@ObservedObject`.
///
/// Reading `delegate.status` directly inside the `MenuBarExtra` builder compiles and runs
/// but does not re-render: the menu kept showing "Starting…" while dictation was working
/// perfectly, which is precisely the "app lies about its own state" failure the status
/// line exists to prevent. An explicit `@ObservedObject` in a child view establishes the
/// subscription that the scene-level read does not.
private struct MenuContent: View {
    @ObservedObject var delegate: AppDelegate

    var body: some View {
        Text(delegate.status)
        Divider()
        OpenMurmurButton()
        Divider()
        Button("Grant Accessibility…") {
            EventTapHotkeySource.requestAccessibilityPermission()
        }
        // Above the media switch, because it is the bigger one: with dictation off the
        // other has nothing to act on.
        Toggle("Dictation", isOn: Binding(
            get: { delegate.dictationEnabled },
            set: { delegate.dictationEnabled = $0 }
        ))
        Toggle("Pause media while dictating", isOn: Binding(
            get: { delegate.pausesMedia },
            set: { delegate.pausesMedia = $0 }
        ))
        .disabled(!delegate.dictationEnabled)
        if let device = AudioDevices.current() {
            // Named rather than silently tolerated. A Bluetooth mic in its hands-free
            // profile transcribes noticeably worse, and the cause is invisible otherwise.
            if AudioDevices.isDegraded(sampleRate: device.sampleRate) {
                Text("Microphone: \(device.name) (low quality mode)")
            } else {
                Text("Microphone: \(device.name)")
            }
        }
        Divider()
        Button("Quit") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}

/// Opens the notetaker window.
///
/// A separate view because `openWindow` is an environment action, and the menu's own
/// buttons are built in a context that does not carry it.
private struct OpenMurmurButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Open Murmur…") {
            NSApp.activate(ignoringOtherApps: true)
            // Ordering an existing hidden window front, and only opening a fresh one if
            // there is genuinely none, so this does not stack duplicates.
            if let existing = NSApp.windows.first(where: { $0.title == "Murmur" }) {
                existing.makeKeyAndOrderFront(nil)
            } else {
                openWindow(id: MurmurApp.mainWindowID)
            }
        }
        .keyboardShortcut("o")
        // The Dock icon arrives here, because the app delegate has no way to reach
        // `openWindow` and this view is mounted for as long as the menu bar item is.
        .onReceive(NotificationCenter.default.publisher(for: .openMainWindowRequested)) { _ in
            NSApp.activate(ignoringOtherApps: true)
            if let existing = NSApp.windows.first(where: { $0.title == "Murmur" }) {
                existing.makeKeyAndOrderFront(nil)
            } else {
                openWindow(id: MurmurApp.mainWindowID)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject,
    UNUserNotificationCenterDelegate, NSWindowDelegate {
    private var hotkeySource: EventTapHotkeySource?
    private var controller: DictationController?
    private var permissionPoll: Timer?
    private let settings = DictationSettings()
    private let store: SettingsStore
    private var stored: MurmurSettings

    /// Where the settings document lives, for the menu item that reveals it.
    var settingsFileURL: URL { store.fileURL }

    /// What dictation is actually doing. A dictation app that silently does nothing is
    /// indistinguishable from a broken one, so the menu always states the real situation.
    ///
    /// Published as the state rather than as a sentence, so the menu's wording and the
    /// keyboard tap's existence come from the same value. See `DictationAvailability`.
    @Published private(set) var availability: DictationAvailability = .starting

    /// The one line the menu bar and Settings show.
    var status: String { availability.menuText }

    /// Whether the dictation key is watched at all.
    ///
    /// Switching it off tears the keyboard tap down rather than keeping it and ignoring
    /// it, so the key goes back to whatever macOS does with it. Persisted, so it survives
    /// a relaunch: a switch that quietly turned itself back on would be worse than none.
    @Published var dictationEnabled: Bool {
        didSet {
            guard dictationEnabled != oldValue else { return }
            persist { $0.dictationEnabled = dictationEnabled }
            Log.event("dictation.switched", ["on": "\(dictationEnabled)"])
            if dictationEnabled { start() } else { stopListening() }
        }
    }

    /// Pause whatever is playing for the duration of a take. Persisted, and read live by
    /// the pauser, so flipping it mid-take still lets a resume that is already owed run.
    @Published var pausesMedia: Bool {
        didSet { persist { $0.pausesMediaDuringDictation = pausesMedia } }
    }

    /// Writes one change through to the settings file, re-reading it first.
    ///
    /// `stored` is a snapshot taken at launch, and the Settings window writes the same
    /// file from a copy of its own. Saving this snapshot therefore put back whatever
    /// Settings had changed since it was taken, so flipping a menu item could revert a
    /// vault folder chosen a minute earlier. Re-reading means a write carries its own
    /// change and nothing else.
    private func persist(_ change: (inout MurmurSettings) -> Void) {
        var fresh = store.load()
        change(&fresh)
        stored = fresh
        Log.attempt("settings.save") { try store.save(fresh) }
    }

    override init() {
        let store = SettingsStore()
        // Asked before `load()`, which writes during migration and would make the file
        // exist by the time we looked.
        let isFirstLaunch = !store.hasStoredSettings
        var loaded = store.load()

        if isFirstLaunch {
            // Something to see on the first take rather than an empty vocabulary. These
            // are the terms the real vault actually got wrong: every take wrote "murmur"
            // in lowercase. Edit or delete them in the settings file.
            loaded.refinery.vocabulary = [
                VocabularyEntry(spoken: "murmur", written: "Murmur"),
                VocabularyEntry(spoken: "four th street", written: "4th Street"),
                VocabularyEntry(spoken: "parakeet", written: "Parakeet"),
            ]
            Log.attempt("settings.seed") { try store.save(loaded) }
        }

        self.store = store
        self.stored = loaded
        self.pausesMedia = loaded.pausesMediaDuringDictation
        self.dictationEnabled = loaded.dictationEnabled
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.event("app.launch", ["version": Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"])
        UNUserNotificationCenter.current().delegate = self
        MeetingReminders().registerCategory()
        adoptMainWindow()
        reconcileLoginItem()
        // Reads as `.off` and builds nothing when the switch is off, so a launch with
        // dictation disabled does not load a speech model for a feature nobody is using.
        start()
    }

    /// Makes the system agree with the stored preference.
    ///
    /// Registration is tied to the app's path, so a copy that moves, or one that failed to
    /// register from a build directory, would otherwise stay silently off while the switch
    /// claimed it was on.
    private func reconcileLoginItem() {
        let store = SettingsStore()
        let wanted = store.load().launchesAtLogin
        guard wanted != LoginItem.isEnabled else { return }
        if let problem = LoginItem.setEnabled(wanted) {
            // Logged rather than shown. This wrote the dictation status line, which
            // `start()` overwrites in the same run loop turn a few lines later, so the
            // message has never been readable. The Settings switch reports its own
            // failures when the user flips it, which is where one is worth seeing.
            Log.failure("loginItem.reconcile.failed", ["error": problem])
        }
    }

    /// Murmur is a background tool with a window, not a window with a background tool.
    /// Closing the window has to leave the dictation key working, so the app does not quit
    /// with its last window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Clicking the Dock icon brings the window back rather than doing nothing.
    func applicationShouldHandleReopen(
        _ sender: NSApplication, hasVisibleWindows: Bool
    ) -> Bool {
        guard !hasVisibleWindows else { return true }
        // `showMainWindow` can only front a window that exists, and on a launch that
        // suppressed the scene there is none: clicking the Dock icon did nothing at all
        // until something else had opened the window first. Building one needs
        // `openWindow`, which is an environment action and lives in a view, so the menu
        // bar's own view is asked to do it.
        if mainWindow == nil {
            NotificationCenter.default.post(name: .openMainWindowRequested, object: nil)
        } else {
            showMainWindow()
        }
        return true
    }

    /// Closing hides the window instead of destroying it.
    ///
    /// A SwiftUI `Window` scene is torn down when closed, and reopening it needs the
    /// `openWindow` action, which exists only inside a view. Keeping the window alive and
    /// merely hidden means the Dock icon and the menu bar can both bring it straight back.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    private var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.contains(MurmurApp.mainWindowID) == true }
            ?? NSApp.windows.first { $0.contentView != nil && $0.canBecomeMain && $0.title == "Murmur" }
    }

    /// The window exists a moment after launch, so adoption waits for the run loop.
    private func adoptMainWindow() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.mainWindow?.delegate = self
        }
    }

    /// Show the reminder even when Murmur is the frontmost app: the point is that you are
    /// about to be in a meeting, which is true whatever you happen to be looking at.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    /// Tapping the reminder, or its "Take notes" action, hands the meeting to the window.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        guard let id = info[MeetingReminders.meetingIDKey] as? String else { return }
        await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
            NotificationCenter.default.post(
                name: MeetingReminders.takeNotesRequested,
                object: nil,
                userInfo: [MeetingReminders.meetingIDKey: id]
            )
        }
    }

    /// Gets dictation to where it should be, and is safe to call again.
    ///
    /// One entry point rather than three, because it is now reached from launch, from the
    /// permission poll, and from the switch being turned back on, and each of those used
    /// to need to know how much of the setup had already happened.
    private func start() {
        guard dictationEnabled else {
            availability = .off
            return
        }
        guard EventTapHotkeySource.hasAccessibilityPermission else {
            availability = .needsAccessibility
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
        if controller == nil { buildController() }
        listen()
    }

    /// Builds the dictation pipeline. Once per launch: it loads a speech model, so doing
    /// it again on every flip of the switch would pay that cost for nothing.
    private func buildController() {
        let transcriber = ParakeetTranscriber(version: .englishOnly)
        let blocked = settings.blockedBundleIDs
        let refinery = Refinery(
            settings: stored.refinery,
            normalizer: FluidAudioNormalizer()
        )

        let controller = DictationController(
            transcriber: transcriber,
            recorder: MicRecorder(inputDevice: stored.inputDevice),
            injector: CGEventInjector(),
            // The vault the user actually chose, not `DictationSettings`' own default.
            // `settings` here is a freshly built defaults object, so this wrote every take
            // to ~/Documents/Murmur while the notes went to the folder in the settings
            // file: months of dictation history in a folder nobody was looking at, with
            // "take.saved" in the log saying it had worked.
            writer: VaultWriter(root: stored.vaultRoot ?? DictationSettings.defaultVaultRoot),
            pill: PillPanel(),
            // Read from the file on each take rather than from `stored`, the launch
            // snapshot, because the switch lives in the Settings window, which writes the
            // file and nothing else. A few hundred bytes, once a sentence.
            clipboard: SystemClipboard(isEnabled: {
                SettingsStore().load().copiesDictationToClipboard
            }),
            refinery: refinery,
            // Off unless asked for. It costs a second, and dictation's promise is speed.
            tidier: stored.cleansDictationWithModel == true ? FoundationModelsTidier() : nil,
            mediaPauser: SystemMediaPauser(isEnabled: { [weak self] in self?.pausesMedia ?? false }),
            contextProvider: { CGEventInjector.currentContext(blockedBundleIDs: blocked) },
            appNameProvider: {
                NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
            },
            settledDisplaySeconds: settings.settledDisplaySeconds
        )
        self.controller = controller

        // Pay the model load cost now, so the first take is not slow.
        Task { try? await transcriber.prewarm() }
    }

    /// Starts watching the keyboard.
    ///
    /// Guarded on there being no tap already, because this is reached from the switch as
    /// well as from launch, and a second tap would leave the first one running with
    /// nothing holding it.
    private func listen() {
        guard let controller, hotkeySource == nil else { return }
        let source = EventTapHotkeySource(key: settings.key) { action in
            Task { @MainActor in await controller.handle(action) }
        }
        do {
            try source.start()
            hotkeySource = source
            availability = .listening(settings.key)
        } catch {
            // The tap's error explains why it could not be created. Swallowing it leaves a
            // silently dead app, which is the worst failure this product has.
            availability = .unavailable(error.localizedDescription)
        }
    }

    /// Stops watching the keyboard, and lets go of anything the switch interrupted.
    private func stopListening() {
        permissionPoll?.invalidate()
        permissionPoll = nil
        hotkeySource?.stop()
        hotkeySource = nil
        // A take that was running when the switch went off has nowhere to land: the key
        // that would have committed it is no longer watched, so without this it would hold
        // the microphone and leave the pill on screen until the app quit.
        if let controller { Task { await controller.handle(.cancel) } }
        availability = .off
    }
}
