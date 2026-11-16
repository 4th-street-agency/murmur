import AppKit
import MurmurCore
import MurmurUI
import SettingsKit
import SwiftUI
import Vault

// Draws Murmur's screens offscreen, to PNG, without launching Murmur.
//
// The app cannot be launched a second time to be looked at: a second copy fights the
// running one over the vault, the dictation key and the menu bar item, and driving the
// running one means taking over the screen of the person using it. This is a separate
// executable with its own bundle identifier, no event tap, no menu bar item and no
// window ever ordered on screen.
//
// Run it through `scripts/snapshots.sh`, which sets `CFFIXED_USER_HOME` to a throwaway
// folder before launch. Foundation reads that once at start-up, so every path this
// process derives from the home folder (the settings file, the default vault, the log)
// lands in the throwaway folder instead of the real one. That is checked below rather
// than trusted, because getting it wrong would write sample notes into the user's vault.

let home = FileManager.default.homeDirectoryForCurrentUser
guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil,
      !home.path.hasPrefix("/Users/") else {
    FileHandle.standardError.write(Data(
        "Refusing to run: home is \(home.path). Use scripts/snapshots.sh.\n".utf8))
    exit(2)
}

let output = URL(fileURLWithPath:
    ProcessInfo.processInfo.environment["SNAPSHOT_OUT"] ?? home.appendingPathComponent("out").path)
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

// MARK: - Sample data

let vault = home.appendingPathComponent("Documents/Murmur", isDirectory: true)
try? FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)

MainActor.assumeIsolated {
    var settings = MurmurSettings(vaultRoot: vault, hasCompletedSetup: true)
    settings.syncsVaultWithGit = false
    try? SettingsStore().save(settings)
}

let day: TimeInterval = 86_400
let now = Date()

let notes: [Note] = [
    Note(
        title: "Pricing page review",
        startedAt: now.addingTimeInterval(-2 * 3600),
        thoughts: """
            Attendees: Maya Chen, Jordan Ellis

            ## Decisions
            - Lead with the annual plan
            - Drop the comparison table below the fold
              - LED video walls in the lobby
              - [ ] Price the second screen

            ## Follow ups
            - **How involved do they want to be in the content?**
            - [ ] Jordan to send revised copy by Friday
            - [x] Share the heatmap from last week
            """,
        transcript: "Okay so the main thing from the heatmap is that nobody scrolls past the second plan. We should lead with annual and move the comparison table down.",
        summary: "Agreed to lead with the annual plan and move the comparison table below the fold. Jordan sends revised copy by Friday.",
        tags: ["clients", "pricing", "web"]),
    Note(
        title: "Weekly sync",
        startedAt: now.addingTimeInterval(-1 * day),
        thoughts: "Attendees: Sam Ortiz\n\n- Hiring plan for Q1\n- Office move",
        transcript: "Let's start with hiring.",
        tags: ["team"]),
    Note(
        title: "Onboarding interviews",
        startedAt: now.addingTimeInterval(-3 * day),
        thoughts: "Three people got stuck at the permissions step.",
        tags: ["research"]),
    Note(
        title: "Garage door site launch checklist",
        startedAt: now.addingTimeInterval(-6 * day),
        thoughts: "- [ ] Redirect map\n- [ ] Sitemap\n- [ ] Ads final URLs",
        tags: ["clients", "launch"],
        folder: "Clients"),
    Note(
        title: "Ideas",
        startedAt: now.addingTimeInterval(-12 * day),
        thoughts: "A menu bar timer that knows which meeting you are in."),
]

let apps = [("Slack", "com.tinyspeck.slackmacgap"), ("Notes", "com.apple.Notes"),
            ("Mail", "com.apple.mail"), ("Linear", "com.linear")]
let phrases = [
    "Following up on the pricing page, can we lead with the annual plan",
    "Thanks, that works for me. Let's pick it up on Thursday",
    "The redirect map is ready for review, two URLs still need a home",
    "Can you send the heatmap from last week when you get a chance",
]
let takeWriter = VaultWriter(root: vault)
/// Where the first sample note was written, so the open-note render opens the saved file
/// rather than a copy with no file behind it, which saving on close would duplicate.
nonisolated(unsafe) var openableNote: Note?
let seeded = DispatchSemaphore(value: 0)
Task.detached {
    let writer = NoteWriter(root: vault)
    for (index, note) in notes.enumerated() {
        do {
            let url = try await writer.save(note)
            if index == 0 {
                var saved = note
                saved.fileURL = url
                openableNote = saved
            }
        } catch {
            FileHandle.standardError.write(Data("Could not seed a note: \(error)\n".utf8))
        }
    }
    for index in 0..<46 {
        let app = apps[index % apps.count]
        let take = DictationTake(
            startedAt: now.addingTimeInterval(-Double(index % 23) * day - Double(index) * 600),
            text: phrases[index % phrases.count],
            appName: app.0, appBundleID: app.1,
            confidence: 0.96, duration: 6 + Double(index % 5) * 2,
            wasInserted: true)
        try? await takeWriter.append(take)
    }
    seeded.signal()
}
seeded.wait()

// MARK: - Rendering

/// Draws `view` at `size` into a window that is never shown, in one appearance.
///
/// A window rather than a bare hosting view, because text views and anything else backed
/// by AppKit lay out only once they have one. The run loop is turned for a moment first
/// so `onAppear` and `.task` work, which is where most panes load their content, has run.
@MainActor
func render<V: View>(_ name: String, size: CGSize, settle: TimeInterval = 0.8, @ViewBuilder _ view: () -> V) {
    for dark in [false, true] {
        let host = NSHostingView(rootView: view().frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: host.frame, styleMask: [.titled, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        host.layoutSubtreeIfNeeded()

        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
        host.cacheDisplay(in: host.bounds, to: rep)
        let file = output.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
        print(file.lastPathComponent)
        window.contentView = nil
    }
}

MainActor.assumeIsolated {
    // An empty filter means everything. The runner always sets the variable, and
    // `contains("")` is false, so treating empty as a filter drew nothing at all.
    let only = ProcessInfo.processInfo.environment["SNAPSHOT_ONLY"].flatMap { $0.isEmpty ? nil : $0 }
    func wanted(_ name: String) -> Bool { only.map { name.contains($0) } ?? true }

    let settings = AppSettings()
    let delegate = AppDelegate()
    let window = CGSize(width: 1040, height: 660)

    for pane in Pane.allCases where wanted("window-\(pane.rawValue)") {
        render("window-\(pane.rawValue)", size: window, settle: 1.2) {
            MainWindow(settings: settings, delegate: delegate, selection: pane)
        }
    }

    if wanted("window-note"), let note = openableNote {
        /// A fresh model for every drawing. Taking a window down closes the note it shows,
        /// so a model shared between the light and dark pass drew the list the second time.
        @MainActor func opened() -> NotetakerModel {
            let model = NotetakerModel()
            model.vaultRoot = vault
            model.syncsWithGit = false
            model.open(note)
            return model
        }
        render("window-note", size: window, settle: 1.2) {
            MainWindow(settings: settings, delegate: delegate, selection: .notetaker, notetaker: opened())
        }
        render("narrow-note", size: CGSize(width: 420, height: 720), settle: 1.2) {
            MainWindow(settings: settings, delegate: delegate, selection: .notetaker, notetaker: opened())
        }
    }

    if wanted("narrow-list") {
        render("narrow-list", size: CGSize(width: 420, height: 720), settle: 1.2) {
            MainWindow(settings: settings, delegate: delegate, selection: .notetaker)
        }
    }

    if wanted("onboarding") {
        render("onboarding", size: CGSize(width: 640, height: 580), settle: 5.6) {
            OnboardingSheet(settings: settings) {}
        }
    }

    if wanted("demo") {
        // The setup demo at two moments of its loop: holding the key, and the words landed.
        render("demo-listening", size: CGSize(width: 576, height: 244), settle: 2.0) { SetupDemo() }
        render("demo-landed", size: CGSize(width: 576, height: 244), settle: 6.0) { SetupDemo() }
    }

    if wanted("pill") {
        let bars: [Float] = (0..<24).map { index in Float(0.25 + 0.6 * abs(sin(Double(index) * 0.7))) }
        let states: [(String, PillState)] = [
            ("listening", .listening),
            ("latched", .latched),
            ("transcribing", .transcribing),
            ("settled", .settled(text: "Thanks, that works for me.")),
            ("error", .error(message: "Murmur will not type into a password field.", text: "hunter2")),
        ]
        for (name, state) in states {
            render("pill-\(name)", size: CGSize(width: 420, height: 80), settle: 0.3) {
                PillView(state: state, bars: bars)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(white: 0.5).opacity(0.25))
            }
        }
    }
}

exit(0)
