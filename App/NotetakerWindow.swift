import AudioCapture
import CalendarKit
import Dictation
import Intelligence
import MediaControl
import MurmurCore
import MurmurUI
import SettingsKit
import SpeechCore
import SwiftUI
import Vault

/// What the note is doing right now.
///
/// This replaced a free-text status line in the footer. A sentence in the corner that
/// changed a dozen ways was read as a label and ignored, so the state moved onto the
/// record button, which is the control it describes and the thing already being looked at.
enum NotePhase: Equatable {
    case idle
    case recording
    case transcribing
    case summarising

    /// The record button's label.
    var label: String {
        switch self {
        // "Record", as the phone says. "Start" named no action, and the two apps used
        // different words for the same button.
        case .idle: "Record"
        case .recording: "Recording"
        case .transcribing: "Transcribing\u{2026}"
        case .summarising: "Summarising\u{2026}"
        }
    }

    /// Whether pressing the button now means anything.
    var acceptsPress: Bool { self == .idle || self == .recording }
}

/// Drives one note: the text you type, and the audio this Mac hears.
@MainActor
final class NotetakerModel: ObservableObject {
    @Published var note = Note()
    @Published private(set) var notes: [Note] = []
    @Published private(set) var folders: [String] = []
    @Published var isEditing = false
    @Published private(set) var phase: NotePhase = .idle
    /// Something went wrong and the user has to be told. Nil the rest of the time.
    ///
    /// Separate from `phase` because a failure is not a state the note is in, it is an
    /// event that happened to it, and it has to survive the phase returning to idle.
    @Published var problem: String?
    /// Something happened that the user did not ask for and should know about. Nil the
    /// rest of the time.
    ///
    /// Separate from `problem` because the one thing this carries is not a failure. A
    /// recording that stopped itself when the call ended is the feature working, and
    /// saying so with a warning triangle would read as something having gone wrong.
    @Published var notice: String?
    @Published private(set) var level: Float = 0

    var isRecording: Bool { phase == .recording }

    /// Set from settings, so a changed folder or microphone choice applies to the next
    /// recording without relaunching the app.
    var vaultRoot: URL = DictationSettings.defaultVaultRoot { didSet { refresh() } }
    var includesMicrophone = true
    /// Whether a meeting note's recording stops itself when the call ends. From settings,
    /// so turning it off applies to the next recording without relaunching.
    var stopsWhenMeetingEnds = true

    @Published private(set) var isSummarising = false
    /// Why summaries are unavailable, or nil when they work.
    ///
    /// Held as state rather than asked for while a view is being built. Reading
    /// `SystemLanguageModel.default.availability` inside a body puts a system framework
    /// call on the layout path, re-run on every pass, and a view body has to be cheap and
    /// free of side effects. Resolved once, here, and published.
    @Published private(set) var summariserUnavailableReason: String?
    @Published private(set) var hasCheckedSummariser = false
    /// Whether this note came from the calendar. Meeting notes summarise themselves when
    /// the recording stops, because a meeting has a natural end and a summary is the whole
    /// point of having recorded it. A note you started by hand does not: you may be mid
    /// thought, and writing over it uninvited would be presumptuous.
    private var startedFromMeeting = false
    /// The pending autosave, cancelled and replaced on every keystroke.
    private var autosave: Task<Void, Never>?

    private var recorder: SystemAudioRecorder?
    private var meetingWatcher: MeetingEndWatcher?
    private let transcriber: Transcriber
    private let summarizer = FoundationModelsSummarizer()

    init(transcriber: Transcriber = ParakeetTranscriber(version: .englishOnly)) {
        self.transcriber = transcriber
    }

    private var writer: NoteWriter { NoteWriter(root: vaultRoot) }

    /// Keeps the vault in step with its remote, when it has one.
    var syncsWithGit = true
    private var pushTask: Task<Void, Never>?

    /// Pushes a little after the last change rather than on every keystroke.
    ///
    /// Autosave fires constantly while a note is being written, and a commit per keystroke
    /// would be a history nobody can read and a push nobody asked for.
    func syncAfterChange(_ what: String) {
        guard syncsWithGit else { return }
        pushTask?.cancel()
        let root = vaultRoot
        pushTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .background) {
                VaultGit(root: root).push(what)
            }.value
        }
    }

    /// Brings down what was written elsewhere, then reloads the list.
    func syncFromRemote() async {
        guard syncsWithGit else { return }
        let root = vaultRoot
        let changed = await Task.detached(priority: .background) {
            VaultGit(root: root).pull()
        }.value
        if changed { refresh() }
    }

    func refresh() {
        let writer = self.writer
        Task {
            notes = await writer.list()
            folders = await writer.folderNames()
        }
    }

    func newNote(template: NoteTemplate? = nil, folder: String? = nil, tags: [String] = []) {
        // Swapping the note out while the recorder is running would hand the transcript
        // to whichever note happened to be open when it finished, which is not the note
        // that was being recorded. Cheap to hit by accident now that Cmd-N exists.
        guard !isRecording else {
            problem = "Stop the recording first, or its transcript will land in the wrong note."
            return
        }
        note = Note(
            thoughts: template?.body ?? "", tags: tags, style: template?.name, folder: folder)
        startedFromMeeting = false
        isEditing = true
        phase = .idle
        problem = nil
        notice = nil
    }

    /// Begins a note for a meeting, titled and stamped with who is in it.
    ///
    /// The attendees go into the thoughts pane rather than a separate field, so the note
    /// stays a plain Markdown file with nothing hidden in a database.
    func startNote(from meeting: Meeting, template: NoteTemplate? = nil) {
        var seeded = Note(title: meeting.title, startedAt: Date())
        var opening = ""
        if !meeting.attendees.isEmpty {
            opening = "Attendees: " + meeting.attendees.joined(separator: ", ") + "\n\n"
        }
        seeded.thoughts = opening + (template?.body ?? "")
        seeded.style = template?.name
        note = seeded
        startedFromMeeting = true
        isEditing = true
        phase = .idle
        problem = nil
        notice = nil
    }

    /// Opens a note, including the one currently being recorded.
    ///
    /// The old guard refused every open while recording, silently. Leaving a note mid
    /// recording therefore made it unreachable: the back button cleared `isEditing`
    /// without stopping the recorder, and every attempt to get back in did nothing and
    /// said nothing, with the record button gone because it lives inside the note. The
    /// only way out was to quit the app, which loses the take.
    ///
    /// Returning to the note being recorded is not the thing the guard was protecting
    /// against. Opening a *different* one is, because the transcript would land in
    /// whichever note happened to be open when it finished.
    func open(_ note: Note) {
        if isRecording, note.id != self.note.id {
            problem = "Stop the recording first. Its transcript belongs to \(self.note.displayTitle)."
            Log.event("note.open.refused", ["reason": "recording", "wanted": note.displayTitle])
            // Put the user back in the note that is actually recording, rather than
            // leaving them on a list with a running recorder they cannot see.
            isEditing = true
            return
        }
        Log.event("note.open", ["title": note.displayTitle, "recording": "\(isRecording)"])
        if !isRecording { self.note = note }
        startedFromMeeting = false
        isEditing = true
        if !isRecording { phase = .idle }
        problem = nil
        notice = nil
    }

    /// Leaves the note, writing it first. Called by the back button and by closing.
    /// Leaves the note. The recorder keeps running, and the note stays reachable.
    func closeNote() {
        autosave?.cancel()
        if note.hasContent { save() }
        isEditing = false
        Log.event("note.close", ["recording": "\(isRecording)", "title": note.displayTitle])
    }

    // MARK: - Tagging

    /// Adds a tag to notes, on disk.
    func addTag(_ raw: String, to notes: [Note]) {
        change(notes) { $0.tags = NoteTagging.adding(raw, to: $0.tags) }
    }

    /// Takes a tag off notes, on disk.
    func removeTag(_ tag: String, from notes: [Note]) {
        change(notes) { $0.tags = NoteTagging.removing(tag, from: $0.tags) }
    }

    /// Writes a change to several notes, keeping the one open in the editor in step.
    ///
    /// The editor holds its own copy of the note. Writing a tag onto the file without
    /// telling it would work until the next autosave, which would write the editor's copy
    /// back over the top and take the tag with it.
    private func change(_ notes: [Note], _ edit: @escaping (inout Note) -> Void) {
        let writer = self.writer
        let openID = note.id
        Task {
            for note in notes {
                var changed = note
                edit(&changed)
                guard changed != note else { continue }
                do {
                    let url = try await writer.save(changed)
                    if note.id == openID {
                        self.note = changed
                        self.note.fileURL = url
                    }
                } catch {
                    problem = "Could not save the note. \(error.localizedDescription)"
                    Log.failure("note.change.failed", ["title": note.displayTitle])
                }
            }
            refresh()
        }
    }

    // MARK: - Deleting

    /// Moves notes to the vault's trash folder.
    ///
    /// Not a destruction. `NoteWriter.delete` moves the file to `notes/.trash` beside the
    /// vault, where Finder can still reach it, because these are the user's own Markdown
    /// files and an app has no business shredding them.
    ///
    /// The note being recorded into is refused. Its file is where the transcript is about
    /// to land, and deleting it now would leave a running recorder writing to nothing.
    func delete(_ notes: [Note]) {
        let live = isRecording ? note : nil
        let doomed = NoteDeletion.allowed(notes, recording: live)
        if !NoteDeletion.refused(notes, recording: live).isEmpty {
            problem = "Stop the recording first. \(note.displayTitle) is still being written."
            Log.event("note.delete.refused", ["reason": "recording", "title": note.displayTitle])
        }
        guard !doomed.isEmpty else { return }

        let writer = self.writer
        let wasOpen = doomed.contains { $0.id == self.note.id }
        // Stopped before the first file moves, not after the last. An autosave that fired
        // in between would write the open note straight back out of the trash.
        if wasOpen { autosave?.cancel() }

        Task {
            for doomedNote in doomed {
                do {
                    try await writer.delete(doomedNote)
                    Log.event("note.delete", ["title": doomedNote.displayTitle])
                } catch {
                    problem = "Could not delete. \(error.localizedDescription)"
                    Log.failure("note.delete.failed", ["title": doomedNote.displayTitle])
                }
            }
            if wasOpen {
                note = Note()
                isEditing = false
                phase = .idle
            }
            refresh()
            syncAfterChange("Notes changed on this Mac")
        }
    }

    // MARK: - Folders

    @discardableResult
    func createFolder(named raw: String) async -> String? {
        let writer = self.writer
        do {
            let name = try await writer.createFolder(named: raw)
            refresh()
            return name
        } catch {
            problem = error.localizedDescription
            return nil
        }
    }

    /// Moves the open note into a folder, or out of all of them when given nil.
    func move(to folder: String?) {
        note.folder = folder
        save()
    }

    /// Moves any note, open or not. This is what a drag onto a folder tile calls.
    ///
    /// Writes the note to its new home and lets the writer delete the file it came from,
    /// which is the same path a retitle takes. Nothing is moved with `FileManager`
    /// directly: the note's contents decide its filename, so a move is a save.
    func move(_ note: Note, to folder: String?) {
        guard note.folder != folder else { return }
        var moved = note
        moved.folder = folder
        let writer = self.writer
        Task {
            do {
                let url = try await writer.save(moved)
                // If the note that just moved is also the one open in the editor, the
                // editor's copy has to learn where it went, or its next save would write
                // it back to the folder it was dragged out of.
                if self.note.fileURL == note.fileURL {
                    self.note.folder = folder
                    self.note.fileURL = url
                }
                refresh()
            } catch {
                problem = "Could not move the note. \(error.localizedDescription)"
            }
        }
    }

    /// Shapes the open note with a template.
    ///
    /// Adds rather than replaces. A style picked halfway through a meeting arrives when
    /// there is already typing in the note, and a template that overwrote it would
    /// destroy the very thing the note is for. Re-picking the current style does nothing,
    /// so a second visit to the menu cannot paste the headings in twice.
    func apply(_ template: NoteTemplate) {
        guard note.style != template.name else { return }
        note.style = template.name
        let body = template.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        if note.thoughts.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            note.thoughts = template.body
        } else {
            note.thoughts += "\n\n" + template.body
        }
    }

    // MARK: - Recording

    func toggleRecording() {
        guard phase.acceptsPress else { return }
        Task { isRecording ? await stop() : await start() }
    }

    private func start() async {
        let recorder = SystemAudioRecorder(includesMicrophone: includesMicrophone)
        self.recorder = recorder
        do {
            problem = nil
        notice = nil
            try await recorder.start { [weak self] level in
                Task { @MainActor in self?.level = level }
            }
            phase = .recording
            watchForTheEndOfTheCall()
        } catch {
            self.recorder = nil
            phase = .idle
            Log.failure("record.start.failed", ["error": error.localizedDescription])
            problem = "Could not start recording. \(error.localizedDescription)"
        }
    }

    private func stop() async {
        stopWatchingForTheEndOfTheCall()
        level = 0
        phase = .transcribing
        guard let recorder else { phase = .idle; return }
        let samples = await recorder.stop()
        self.recorder = nil

        guard !samples.isEmpty else {
            phase = .idle
            problem = "Nothing was captured. Was anything playing?"
            return
        }
        do {
            let result = try await transcriber.transcribe(samples)
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                problem = "Captured audio, but no speech was recognised."
            } else {
                // Appended, not replaced: one note can hold several recorded stretches.
                note.transcript += note.transcript.isEmpty ? text : "\n\n\(text)"
                phase = .idle
                save()
                if startedFromMeeting, summarizer.isAvailable {
                    generateSummary()
                    return
                }
            }
        } catch {
            problem = "Could not transcribe. \(error.localizedDescription)"
        }
        phase = .idle
        save()
    }

    /// Watches for the call this note was started for to end, and stops the recording
    /// when it does.
    ///
    /// Only for a note started from the calendar. A note you began yourself has no call
    /// attached to it, so there is nothing whose ending could be inferred, and inferring
    /// one anyway would stop a recording on no evidence.
    ///
    /// The stop is the same stop the button does: the audio captured so far is
    /// transcribed and kept. That is also what makes a wrong stop survivable rather than
    /// final, because pressing record again appends to this same note rather than
    /// starting a new one, and the notice says so.
    private func watchForTheEndOfTheCall() {
        guard startedFromMeeting, stopsWhenMeetingEnds else { return }
        let watcher = MeetingEndWatcher()
        watcher.onEnd = { [weak self] in
            guard let self, self.isRecording else { return }
            Log.event("record.stopped", ["why": "call ended", "title": self.note.displayTitle])
            self.notice = "The call ended, so the recording stopped. "
                + "Press record again to carry on in this note."
            Task { await self.stop() }
        }
        meetingWatcher = watcher
        watcher.start()
    }

    private func stopWatchingForTheEndOfTheCall() {
        meetingWatcher?.stop()
        meetingWatcher = nil
    }

    // MARK: - Summary

    var canSummarise: Bool {
        !isSummarising
            && summariserUnavailableReason == nil
            && !(note.thoughts.isEmpty && note.transcript.isEmpty)
    }

    /// Works out whether summaries are possible, away from any view and off this actor.
    ///
    /// `SystemLanguageModel.default.availability` is a synchronous property that can go out
    /// to another process to answer. Reading it on the main actor, from a `.task` that runs
    /// while the note is being laid out, stalls the window mid-draw, which is what a note
    /// opening to a blank screen looks like from the outside.
    func checkSummariser() {
        guard !hasCheckedSummariser else { return }
        hasCheckedSummariser = true
        let summarizer = self.summarizer
        Task {
            let started = Date()
            let reason = await Self.availability(of: summarizer)
            Log.event("summary.checked", [
                "ms": "\(Int(Date().timeIntervalSince(started) * 1000))",
                "available": "\(reason == nil)",
                "reason": reason ?? "-",
            ])
            summariserUnavailableReason = reason
        }
    }

    /// Asked off the main actor, which is the whole point of it being here.
    private nonisolated static func availability(
        of summarizer: FoundationModelsSummarizer
    ) async -> String? {
        await Task.detached(priority: .userInitiated) { summarizer.unavailableReason }.value
    }

    /// Writes the deliverable from the thoughts and the transcript together.
    func generateSummary() {
        guard canSummarise else {
            // A press that does nothing has to leave a reason behind. This is the one
            // path where the button is on screen and the app declines silently.
            Log.failure("summary.refused", [
                "busy": "\(isSummarising)",
                "unavailable": summariserUnavailableReason ?? "-",
                "thoughts": "\(note.thoughts.count)",
                "transcript": "\(note.transcript.count)",
            ])
            return
        }
        Log.event("summary.begin", [
            "thoughts": "\(note.thoughts.count)", "transcript": "\(note.transcript.count)",
        ])
        isSummarising = true
        phase = .summarising
        let note = self.note
        Task {
            do {
                let summary = try await summarizer.summarise(
                    title: note.displayTitle,
                    thoughts: note.thoughts,
                    transcript: note.transcript
                )
                self.note.summary = summary
                save()
            } catch {
                problem = error.localizedDescription
            }
            isSummarising = false
            phase = .idle
        }
    }

    // MARK: - Saving

    /// Schedules a save for shortly after the typing stops.
    ///
    /// Debounced rather than written per keystroke: the note is one file rewritten whole,
    /// and a save on every character would rewrite it a few hundred times a minute for no
    /// benefit. Cancelled and replaced each time, so the write happens once the user
    /// pauses, and `closeNote` forces it rather than waiting.
    func noteEdited() {
        autosave?.cancel()
        guard note.hasContent else { return }
        autosave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    func save() {
        let saving = self.note
        let writer = self.writer
        Task {
            do {
                let url = try await writer.save(saving)
                // Only if the user has not moved on to a different note in the meantime.
                if self.note.startedAt == saving.startedAt, self.note.fileURL != url {
                    self.note.fileURL = url
                }
                refresh()
                syncAfterChange("note: \(saving.displayTitle)")
            } catch {
                Log.failure("note.save.failed", ["error": error.localizedDescription])
                problem = "Could not save. \(error.localizedDescription)"
            }
        }
    }
}

struct NotetakerPane: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: NotetakerModel
    /// Which folder is being looked inside, or nil for the whole vault.
    @State private var openFolder: String?

    var body: some View {
        Group {
            if model.isEditing {
                NoteDetail(settings: settings, model: model)
            } else {
                NoteList(settings: settings, model: model, openFolder: $openFolder)
            }
        }
        .onAppear {
            model.vaultRoot = settings.vaultRoot
            model.includesMicrophone = settings.document.recordsMicrophoneInNotes
            model.stopsWhenMeetingEnds = settings.document.stopsRecordingWhenMeetingEnds
            model.syncsWithGit = settings.document.syncsVaultWithGit ?? true
            model.refresh()
        }
        // Brings down what an agent wrote while this was closed, and keeps looking. Two
        // minutes rather than seconds: the vault is a folder of notes, not a chat.
        .task {
            while !Task.isCancelled {
                await model.syncFromRemote()
                try? await Task.sleep(for: .seconds(120))
            }
        }
        .onChange(of: settings.vaultRoot) { _, new in model.vaultRoot = new }
        .onChange(of: settings.document.recordsMicrophoneInNotes) { _, new in
            model.includesMicrophone = new
        }
        .onChange(of: settings.document.stopsRecordingWhenMeetingEnds) { _, new in
            model.stopsWhenMeetingEnds = new
        }
    }
}

// MARK: - List

private struct NoteList: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: NotetakerModel
    @Binding var openFolder: String?
    @State private var query = ""
    @State private var makingFolder = false
    /// Which rows are ticked, by note identifier rather than by note. The list is reloaded
    /// from disk whenever anything changes, so the values in it are replaced and only the
    /// identifiers survive. See `NoteSelection`.
    @State private var selection: Set<String> = []
    @State private var selecting = false
    @State private var confirmingDelete = false
    /// The notes a freshly typed tag will land on, or nil when nothing is being typed.
    @State private var taggingNotes: [Note]?
    @State private var newTag = ""

    var body: some View {
        PaneCanvas {
            if let folder = openFolder {
                folderHeader(folder)
            } else {
                PaneHeader(title: "Notetaker") { headerActions }
            }

            // The record button lives inside the note, so leaving one mid recording used
            // to hide the only way to stop it. This is the way back.
            if model.isRecording { recordingBanner }

            // Said here as well as inside a note. A delete refused because a recording is
            // running is refused from this list, and until this was here the refusal went
            // to a banner on a screen the user was not looking at.
            if let problem = model.problem { problemBanner(problem) }
            if let notice = model.notice { noticeBanner(notice) }

            if selecting { selectionBar }

            SearchField(query: $query, placeholder: placeholder)

            // Folders belong to the vault, not to a search result, so the row stays put
            // while a query narrows the notes underneath it, and stays put inside a
            // folder too: that is where you are most likely to want a note moved
            // somewhere else, and hiding the targets there made the drag one-way.
            FolderRow(
                folders: model.folders,
                settings: settings,
                counts: counts,
                total: model.notes.count,
                current: openFolder,
                open: { openFolder = $0 },
                create: { makingFolder = true },
                accept: fileNotes
            )

            notesSection
        }
        .sheet(isPresented: $makingFolder) {
            NewFolderSheet(settings: settings, model: model) { name in
                openFolder = name
            }
        }
        // Ticks refer to notes, and the notes change under them: one gets deleted, or the
        // view steps into a folder that holds fewer. Pruning here keeps the count on the
        // button equal to the number of notes it will actually delete.
        .onChange(of: model.notes) { _, notes in
            selection = NoteSelection.pruned(selection, to: notes)
        }
        .onChange(of: openFolder) { _, _ in stopSelecting() }
        .onChange(of: selecting) { _, isSelecting in
            if !isSelecting { selection.removeAll() }
        }
        .confirmationDialog(
            chosen.count == 1
                ? "Delete this note?"
                : "Delete \(NoteSelection.noteCount(chosen.count))?",
            isPresented: $confirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                model.delete(chosen)
                stopSelecting()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They move to a trash folder inside your vault, so you can get them back "
                + "in Finder.")
        }
        .alert(
            "Add tag",
            isPresented: Binding(get: { taggingNotes != nil }, set: { if !$0 { taggingNotes = nil } })
        ) {
            TextField("acme", text: $newTag)
            Button("Cancel", role: .cancel) { newTag = "" }
            Button("Add") {
                if let notes = taggingNotes { model.addTag(newTag, to: notes) }
                newTag = ""
                taggingNotes = nil
            }
        } message: {
            Text("Several at once with commas. Tags are written into the note's own file.")
        }
    }

    /// The notes the ticks name, in the order the list has them.
    private var chosen: [Note] { NoteSelection.notes(for: selection, in: visible) }

    /// What a right-click acts on: the whole selection when the row is part of it, and
    /// otherwise just the row. Right-clicking a row outside the selection acting on the
    /// selection instead is how a menu deletes the wrong notes.
    private func targets(for note: Note) -> [Note] {
        selecting && selection.contains(note.id) && chosen.count > 1 ? chosen : [note]
    }

    /// Everything that can be done to a note without opening it.
    @ViewBuilder private func rowActions(for note: Note) -> some View {
        let notes = targets(for: note)
        let subject = notes.count == 1
            ? note.displayTitle
            : NoteSelection.noteCount(notes.count)

        if !selecting {
            Button("Open") { model.open(note) }
            Divider()
        }

        Menu("Move to") {
            Button("No folder") { move(notes, to: nil) }
            if !model.folders.isEmpty { Divider() }
            ForEach(model.folders, id: \.self) { folder in
                Button(folder) { move(notes, to: folder) }
            }
        }

        Menu("Add tag") {
            Button("New tag\u{2026}") { taggingNotes = notes }
            let offered = NoteTagging.inUse(across: model.notes)
            if !offered.isEmpty { Divider() }
            ForEach(offered, id: \.self) { tag in
                Button("#\(tag)") { model.addTag(tag, to: notes) }
            }
        }

        // Only what is actually on these notes, so the menu never offers to take off a
        // tag none of them carry.
        let carried = NoteTagging.inUse(across: notes)
        if !carried.isEmpty {
            Menu("Remove tag") {
                ForEach(carried, id: \.self) { tag in
                    Button("#\(tag)") { model.removeTag(tag, from: notes) }
                }
            }
        }

        Divider()

        Button("Delete \(subject)", systemImage: "trash", role: .destructive) {
            model.delete(notes)
            if notes.count > 1 { stopSelecting() }
        }
    }

    private func move(_ notes: [Note], to folder: String?) {
        for note in notes { model.move(note, to: folder) }
        if notes.count > 1 { stopSelecting() }
    }

    private func stopSelecting() {
        selecting = false
        selection.removeAll()
    }

    /// New note and Select, or the way out of selecting.
    @ViewBuilder private var headerActions: some View {
        if selecting {
            Button("Done") { stopSelecting() }
                .buttonStyle(SecondaryPill())
                .keyboardShortcut(.escape, modifiers: [])
                .fixedSize()
        } else {
            HStack(spacing: 8) {
                if !visible.isEmpty {
                    Button("Select") { selecting = true }
                        .buttonStyle(SecondaryPill())
                        .help("Choose several notes to delete")
                        .fixedSize()
                }
                newNoteMenu
            }
        }
    }

    /// How many are ticked, and what can be done with them.
    private var selectionBar: some View {
        HStack(spacing: 10) {
            Text(selection.isEmpty
                ? "Choose notes to delete"
                : "\(NoteSelection.noteCount(selection.count)) selected")
                .font(.system(size: 13, weight: .medium))

            Button(NoteSelection.isEverything(selection, of: visible) ? "Deselect all" : "Select all") {
                selection = NoteSelection.isEverything(selection, of: visible)
                    ? []
                    : Set(visible.map(\.id))
            }
            .buttonStyle(.link)
            .font(.system(size: 12))
            .disabled(visible.isEmpty)

            Spacer(minLength: 8)

            Button(role: .destructive) {
                confirmingDelete = true
            } label: {
                Label("Delete", systemImage: "trash").font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .disabled(selection.isEmpty)
            .keyboardShortcut(.delete, modifiers: .command)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowRadius)
                .fill(Color.accentColor.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.rowRadius)
                        .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1)))
    }

    /// Something worth knowing that is not a failure, said once and dismissible.
    ///
    /// Its own banner rather than reusing the problem one, because a recording that
    /// stopped itself when the call ended is the thing working. An orange warning
    /// triangle would say the opposite.
    private func noticeBanner(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 12))
            Text(text).font(.system(size: 12))
            Spacer(minLength: 8)
            Button {
                model.notice = nil
            } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowRadius)
                .fill(Color.accentColor.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.rowRadius)
                        .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)))
    }

    /// A failure, said once, and dismissible.
    private func problemBanner(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12))
            Text(text).font(.system(size: 12))
            Spacer(minLength: 8)
            Button {
                model.problem = nil
            } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowRadius)
                .fill(Color.orange.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.rowRadius)
                        .strokeBorder(Color.orange.opacity(0.30), lineWidth: 1)))
    }

    /// Says a recording is running, and returns to the note it belongs to.
    private var recordingBanner: some View {
        Button {
            model.open(model.note)
        } label: {
            HStack(spacing: 10) {
                Circle().fill(Color.red).frame(width: 9, height: 9)
                Text("Recording")
                    .font(.system(size: 13, weight: .semibold))
                Text(model.note.displayTitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("Back to note")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: Theme.rowRadius)
                    .fill(Color.red.opacity(0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.rowRadius)
                            .strokeBorder(Color.red.opacity(0.28), lineWidth: 1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var newNoteMenu: some View {
        // A menu rather than a button: choosing the shape of a note is a decision worth
        // making before the meeting starts, not while someone is talking.
        //
        // No primary action. With one, a click made a blank note and the templates were
        // reachable only from a chevron most clicks never touched, so the choice was made
        // by not making it. Opening the menu costs one click and offers Blank in it.
        Menu {
            // Offered explicitly rather than relied on from the stored list, which the
            // user can edit and empty. Any stored template of the same name is dropped
            // so the choice never appears twice.
            Button("Blank") { start(NoteTemplate.blank) }
            Divider()
            ForEach(shaped) { template in
                Button(template.name) { start(template) }
            }
        } label: {
            Label("New note", systemImage: "plus")
        }
        .menuStyle(.button)
        .buttonStyle(PrimaryPill())
        .menuIndicator(.visible)
        .fixedSize()
    }

    /// The templates that actually shape a note, which is all of them bar the empty one.
    private var shaped: [NoteTemplate] {
        settings.templates.filter {
            $0.name.caseInsensitiveCompare(NoteTemplate.blank.name) != .orderedSame
        }
    }

    /// A note started inside a folder is filed there, and picks up that folder's tags.
    /// Filing is the reason the folder was made, so it should not need a second step.
    private func start(_ template: NoteTemplate) {
        guard let folder = openFolder else {
            model.newNote(template: template)
            return
        }
        model.newNote(
            template: template, folder: folder, tags: settings.document.folder(named: folder).tags)
    }

    @ViewBuilder private func folderHeader(_ folder: String) -> some View {
        HStack(spacing: 12) {
            Button {
                openFolder = nil
            } label: {
                Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 24)
            }
            .buttonStyle(.bordered)
            // A capsule, like the back button inside a note. Two back buttons a click apart
            // were two different shapes.
            .buttonBorderShape(.capsule)
            .help("Back to all notes")
            .accessibilityLabel("Back to all notes")

            Image(systemName: settings.document.folder(named: folder).symbol)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
            Text(folder)
                .font(.system(size: 26, weight: .regular, design: .serif))
            Spacer()
            headerActions
        }
    }

    private var placeholder: String {
        openFolder == nil ? "Search notes, or #tag" : "Search this folder"
    }

    @ViewBuilder private var notesSection: some View {
        if visible.isEmpty {
            Text(emptyMessage)
                .font(.callout).foregroundStyle(.tertiary)
        } else {
            // Its own stack rather than children of the page's. The page spaces its blocks
            // 22 points apart, which put as much air between a day's header and its own
            // notes as between one day and the next, and on a vault with a note a day made
            // every note a lone card with a heading over it.
            VStack(alignment: .leading, spacing: 18) {
            ForEach(grouped, id: \.0) { day, notes in
                VStack(alignment: .leading, spacing: 7) {
                Text(day.uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                BorderedList {
                    ForEach(Array(notes.enumerated()), id: \.element.startedAt) { index, note in
                        VStack(spacing: 0) {
                            NoteRow(
                                note: note,
                                showsFolder: openFolder == nil,
                                isSelecting: selecting,
                                isSelected: selection.contains(note.id),
                                open: {
                                    guard selecting else { return model.open(note) }
                                    if selection.contains(note.id) {
                                        selection.remove(note.id)
                                    } else {
                                        selection.insert(note.id)
                                    }
                                },
                                delete: { model.delete([note]) },
                                actions: { rowActions(for: note) })
                            if index < notes.count - 1 {
                                Rectangle().fill(Theme.hairline).frame(height: 1)
                            }
                        }
                    }
                }
                }
            }
            }
        }
    }

    private var emptyMessage: String {
        if !query.trimmingCharacters(in: .whitespaces).isEmpty { return "Nothing matches that." }
        if openFolder != nil { return "This folder is empty. Start a note and it lands here." }
        return "No notes yet. Start one, or open a meeting from your calendar."
    }

    /// Files dropped notes into a folder.
    ///
    /// A reference is resolved against the notes currently loaded rather than trusted.
    /// Anything that does not name a note this list knows about is refused, so the drop
    /// fails visibly instead of writing somewhere unexpected.
    private func fileNotes(_ references: [NoteReference], into folder: String?) -> Bool {
        let paths = Set(references.map(\.path))
        let matches = model.notes.filter { note in
            guard let url = note.fileURL else { return false }
            return paths.contains(url.standardizedFileURL.path)
        }
        guard !matches.isEmpty else { return false }
        for note in matches { model.move(note, to: folder) }
        return true
    }

    /// How many notes each folder holds, so a tile can say so without a second read.
    private var counts: [String: Int] {
        model.notes.reduce(into: [:]) { out, note in
            if let folder = note.folder { out[folder, default: 0] += 1 }
        }
    }

    private var visible: [Note] {
        let base = openFolder.map { folder in model.notes.filter { $0.folder == folder } }
            ?? model.notes
        return NoteSearch.filter(base, query: query)
    }

    private var grouped: [(String, [Note])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: visible) { note -> String in
            if calendar.isDateInToday(note.startedAt) { return "Today" }
            if calendar.isDateInYesterday(note.startedAt) { return "Yesterday" }
            return note.startedAt.formatted(.dateTime.weekday(.abbreviated).month().day())
        }
        return groups
            .sorted { ($0.value.first?.startedAt ?? .distantPast) > ($1.value.first?.startedAt ?? .distantPast) }
            .map { ($0.key, $0.value) }
    }
}

private struct SearchField: View {
    @Binding var query: String
    let placeholder: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
            TextField(placeholder, text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear the search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowRadius).fill(Theme.inset)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.rowRadius)
                        .strokeBorder(Theme.hairline, lineWidth: 1))
        )
    }
}

// MARK: - Folders

private struct FolderRow: View {
    let folders: [String]
    @ObservedObject var settings: AppSettings
    let counts: [String: Int]
    /// Every note in the vault, filed or not, which is what "All notes" means.
    let total: Int
    /// The folder being looked inside, or nil for the whole vault.
    let current: String?
    let open: (String?) -> Void
    let create: () -> Void
    /// Files the dragged notes into a folder, or out of all of them when given nil.
    /// False when none of the references named a note this list knows about.
    let accept: ([NoteReference], String?) -> Bool

    /// How many folders the row shows before it stops. One row, no wrapping and no
    /// scrolling: this is a shelf you glance at, and a shelf that grows a second row has
    /// stopped being glanceable.
    private static let limit = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("FOLDERS")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            // Scrolls sideways rather than overflowing. Seven fixed-width tiles are wider
            // than a narrow window, and a row that simply spills is worse than one that
            // can be pushed along.
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                // First, and outside the six-folder count, because it is where notes
                // come back to rather than another place to put them.
                AllNotesTile(
                    count: total,
                    isCurrent: current == nil,
                    open: { open(nil) },
                    accept: { accept($0, nil) }
                )
                ForEach(shown, id: \.self) { name in
                    FolderTile(
                        name: name,
                        symbol: settings.document.folder(named: name).symbol,
                        count: counts[name] ?? 0,
                        isCurrent: current == name,
                        open: { open(name) },
                        accept: { accept($0, name) }
                    )
                }
                NewFolderTile(action: create)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            }
            // Faded at the trailing edge rather than cut. The shelf scrolls, and a tile
            // sliced through by the page margin read as something broken, not as more.
            // When everything fits, what fades is the empty end of the row.
            .mask(
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 36)
                })
        }
        .padding(.top, 4)
    }

    private var shown: [String] { Array(folders.prefix(Self.limit)) }
}

private struct FolderTile: View {
    let name: String
    let symbol: String
    let count: Int
    let isCurrent: Bool
    let open: () -> Void
    let accept: ([NoteReference]) -> Bool

    @State private var targeted = false

    var body: some View {
        TileShell(targeted: targeted, isCurrent: isCurrent) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: targeted ? "folder.fill.badge.plus" : symbol)
                    .font(.system(size: 16))
                    .foregroundStyle(targeted ? Color.accentColor : .secondary)
                Spacer(minLength: 0)
                Text(name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                Text(count == 1 ? "1 note" : "\(count) notes")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .modifier(TileTap(isCurrent: isCurrent, open: open))
        // The whole tile is the target, not just its text, because a folder being aimed
        // at during a drag is a 132pt square and should behave like one.
        .dropDestination(for: NoteReference.self) { references, _ in
            accept(references)
        } isTargeted: { targeted in
            self.targeted = targeted
        }
        .animation(.easeOut(duration: 0.12), value: targeted)
    }
}

/// The first tile in the row: where a note goes to leave its folder.
///
/// Also the way back out of a folder, since the row is now shown inside one. While you
/// are already looking at all notes it is drawn as the current location and a click has
/// nothing to do, so it stops being a button.
private struct AllNotesTile: View {
    let count: Int
    let isCurrent: Bool
    let open: () -> Void
    let accept: ([NoteReference]) -> Bool

    @State private var targeted = false

    var body: some View {
        TileShell(targeted: targeted, isCurrent: isCurrent) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: targeted ? "tray.and.arrow.down.fill" : "tray.full")
                    .font(.system(size: 16))
                    .foregroundStyle(targeted ? Color.accentColor : .primary)
                Spacer(minLength: 0)
                Text("All notes")
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(count == 1 ? "1 note" : "\(count) notes")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .modifier(TileTap(isCurrent: isCurrent, open: open))
        .dropDestination(for: NoteReference.self) { references, _ in
            accept(references)
        } isTargeted: { targeted in
            self.targeted = targeted
        }
        .animation(.easeOut(duration: 0.12), value: targeted)
        .help(isCurrent
            ? "Drag a note here to take it out of its folder"
            : "Back to all notes, or drag a note here to unfile it")
    }
}

/// The one shape every tile in the row is drawn in, so a folder, the All notes tile and
/// the new-folder tile line up and react to a drag the same way.
private struct TileShell<Content: View>: View {
    let targeted: Bool
    let isCurrent: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(12)
            .frame(width: 132, height: 104, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.groupRadius)
                    .fill(targeted ? Color.accentColor.opacity(0.12) : Theme.inset)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.groupRadius)
                            .strokeBorder(border, lineWidth: targeted || isCurrent ? 2 : 1))
            )
            .contentShape(Rectangle())
    }

    private var border: Color {
        if targeted { return .accentColor }
        // The folder you are inside is marked, so a row that no longer disappears still
        // says where you are.
        if isCurrent { return .primary.opacity(0.35) }
        return Theme.hairline
    }
}

/// A tile is a button, except when it is the place you already are.
private struct TileTap: ViewModifier {
    let isCurrent: Bool
    let open: () -> Void

    func body(content: Content) -> some View {
        if isCurrent {
            content
        } else {
            Button(action: open) { content }.buttonStyle(.plain)
        }
    }
}

/// The last tile in the row: a folder outline with a plus, which makes a new one.
private struct NewFolderTile: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
                Text("New folder")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 132, height: 104)
            .background(
                RoundedRectangle(cornerRadius: Theme.groupRadius)
                    .strokeBorder(
                        Theme.hairline,
                        style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Make a folder")
    }
}

private struct NewFolderSheet: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: NotetakerModel
    let created: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var tags = ""
    @State private var symbol = NoteFolder.defaultSymbol

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New folder")
                .font(.system(size: 20, weight: .regular, design: .serif))

            VStack(alignment: .leading, spacing: 6) {
                Text("Name").font(.caption).foregroundStyle(.secondary)
                TextField("Client work", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(commit)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Tags").font(.caption).foregroundStyle(.secondary)
                TextField("billing, onsite", text: $tags)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(commit)
                Text("Separated by commas. Notes started in this folder begin with these.")
                    .font(.caption2).foregroundStyle(.tertiary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Symbol").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(NoteFolder.symbols, id: \.self) { option in
                        Button {
                            symbol = option
                        } label: {
                            Image(systemName: option)
                                .font(.system(size: 14))
                                .frame(width: 30, height: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(option == symbol ? Theme.hairline : .clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: commit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 400)
    }

    private func commit() {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return }
        Task {
            guard let made = await model.createFolder(named: wanted) else { return }
            // Keyed by the name the folder actually got on disk, which is not always the
            // name that was typed: a slash cannot survive in a path.
            settings.document.folders.removeAll { $0.name == made }
            settings.document.folders.append(
                NoteFolder(name: made, tags: NoteWriter.tags(from: tags), symbol: symbol))
            created(made)
            dismiss()
        }
    }
}

private struct NoteRow<Actions: View>: View {
    let note: Note
    let showsFolder: Bool
    /// Ticking rows rather than opening them. The row keeps its shape either way, so the
    /// list does not rearrange itself when the mode changes under the pointer.
    var isSelecting = false
    var isSelected = false
    let open: () -> Void
    let delete: () -> Void
    /// What right-clicking this row offers. Built by the list, which is what knows the
    /// folders, the tags in use, and whether several rows are ticked.
    @ViewBuilder var actions: () -> Actions

    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 13))
                    .foregroundStyle(isSelecting && isSelected ? Color.accentColor : .secondary)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.displayTitle).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(note.startedAt, format: .dateTime.hour().minute())
                        if showsFolder, let folder = note.folder {
                            Text("\u{00B7}")
                            Text(folder)
                        }
                        if !note.tags.isEmpty {
                            Text("\u{00B7}")
                            Text(note.tags.map { "#\($0)" }.joined(separator: " "))
                                .lineLimit(1)
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(isSelecting && isSelected ? Color.accentColor.opacity(0.10) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A note with no file behind it has never been saved and has nothing to move, so
        // it is not offered as something that can be picked up. Nor is anything while rows
        // are being ticked: a drag then would be aiming at a folder with a full hand.
        .modifier(DraggableNote(note: isSelecting ? nil : note))
        .contextMenu { actions() }
        // On top of the row rather than inside it. A button nested in another button's
        // label does not get the click on macOS; an overlay is a sibling in the z-order
        // and takes it before the row does.
        .overlay(alignment: .trailing) {
            if hovering, !isSelecting {
                DeleteBadge(action: delete).padding(.trailing, 10)
            }
        }
        .onHover { hovering = $0 }
    }

    /// A tick while choosing, and what the note is otherwise.
    private var symbol: String {
        guard isSelecting else { return note.transcript.isEmpty ? "doc.text" : "waveform" }
        return isSelected ? "checkmark.circle.fill" : "circle"
    }
}

/// The small bin that appears at the end of a row under the pointer.
///
/// Quiet until it is pointed at, because it sits over every row in the list and a column
/// of red would read as a warning about the notes rather than a way to remove one. It goes
/// to the trash folder in the vault, the same as every other delete here.
private struct DeleteBadge: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "trash")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovering ? Color.red : Color.secondary)
                .frame(width: 26, height: 26)
                .background(
                    Circle().fill(hovering ? Color.red.opacity(0.12) : Color.primary.opacity(0.06)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Delete this note. It moves to the vault's trash folder.")
        .accessibilityLabel("Delete note")
    }
}

/// Makes a row draggable when, and only when, the note exists on disk.
private struct DraggableNote: ViewModifier {
    let note: Note?

    func body(content: Content) -> some View {
        if let note, let reference = NoteReference(note) {
            content.draggable(reference) {
                // What follows the cursor: the note's name, not a snapshot of the row,
                // which at full width would cover the folders being aimed at.
                Label(note.displayTitle, systemImage: "doc.text")
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(.background))
            }
        } else {
            content
        }
    }
}

// MARK: - Detail

private enum NoteTab: String, CaseIterable, Identifiable {
    case thoughts = "My thoughts"
    case transcript = "Transcript"
    case summary = "Summary"
    var id: String { rawValue }
}

private struct NoteDetail: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: NotetakerModel
    @State private var tab: NoteTab = .thoughts
    @State private var newTag = ""
    @State private var editor = MacEditorHandle()
    /// Briefly, after the note is copied. A button stuck on a tick stops meaning anything
    /// the second time it is pressed.
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Recording sits up here with the back button. It is the one control on this
            // screen with a deadline attached, since a meeting starts whether or not you
            // found the button, and it carries the note's state on its own label.
            HStack(spacing: 12) {
                Button {
                    model.closeNote()
                } label: {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 24)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .help("Back to your notes")
                .accessibilityLabel("Back to your notes")

                Spacer()

                RecordPill(phase: model.phase, level: model.level) {
                    model.toggleRecording()
                }

                // In the corner, because sending someone a note is something you do with
                // the whole note rather than with whatever the caret is near.
                Button { copyNote() } label: {
                    Image(systemName: copied ? "checkmark" : "document.on.document")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 24)
                }
                .buttonStyle(.bordered)
                // A capsule, like the record pill it sits beside and like every control
                // this app draws itself. A bordered button's own corner radius is the one
                // square thing on the row.
                .buttonBorderShape(.capsule)
                .help("Copy this note as Markdown")
                .accessibilityLabel("Copy note as Markdown")
            }
            .padding(.horizontal, 28)
            .padding(.top, 14)

            // A serif title, so a note reads as a document rather than a form.
            TextField("Untitled note", text: $model.note.title, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 34, weight: .regular, design: .serif))
                .lineLimit(1...3)
                .padding(.horizontal, 28)
                .padding(.top, 18)

            filingRow.padding(.horizontal, 28).padding(.top, 10)

            if let problem = model.problem { problemBanner(problem) }
            if let notice = model.notice { noticeBanner(notice) }

            tabBar.padding(.horizontal, 28).padding(.top, 20)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    Log.event("note.tabbar.size", ["h": "\(Int(size.height))"])
                }
            Divider()

            // Bounded, so no tab can push the title, the tabs and the sidebar off the top
            // of the window. `maxHeight: .infinity` below reads like a ceiling and is only
            // a floor: it grows a small view and does nothing to a view asking for more,
            // which is how the summary tab asked for 1549 points in a 445 point pane and
            // took the whole screen with it. See `Bounded`.
            Bounded {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    // Measured, because "the screen is blank" has been guessed at twice and
                    // the logic logs say the view is fine. A size of zero, or one the size
                    // of a continent, is a layout collapse and says so outright.
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        Log.event("note.content.size", [
                            "w": "\(Int(size.width))", "h": "\(Int(size.height))",
                            "tab": tab.rawValue,
                        ])
                    }
            }
                .padding(.horizontal, 28)
                .padding(.top, 16)
                .padding(.bottom, 20)
                .task { model.checkSummariser() }
        }
        // Each layer reports its own size. The content area was measured at 1549 points in
        // a 445 point window, and three guesses at which view demanded that were all wrong
        // when measured: the empty state asks for 103, the editor asks for none at all.
        // Naming the layer is cheaper than another theory.
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            Log.event("note.detail.size", [
                "w": "\(Int(size.width))", "h": "\(Int(size.height))", "tab": tab.rawValue,
            ])
        }
        .background {
            // And the window itself, because a window taller than the screen shows its top
            // corner and nothing else, which is what the blank screenshot looks like.
            WindowWatcher()
        }
        // Saving is automatic, so there is no Save button and nothing to forget to press.
        .onChange(of: model.note) { _, _ in model.noteEdited() }
        .onDisappear { model.closeNote() }
    }

    /// Puts the note on the pasteboard as Markdown, ready to paste into a message.
    ///
    /// Without the front matter the vault keeps. `type:` and `date:` are how this app
    /// finds a note again; to whoever is being sent one they are clutter at the top, and
    /// in most editors they arrive as a table.
    private func copyNote() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(NoteWriter.shareable(model.note), forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    /// Where the note is filed and what it is tagged, under the title.
    ///
    /// Wraps rather than scrolling, which is what the phone does. The things beside the
    /// tags here are controls, and scrolling a control out of sight in a window whose width
    /// the user chose is a worse answer than using a second line. The delete button stays
    /// out of the flow so it keeps its corner however many tags there are.
    private var filingRow: some View {
        HStack(alignment: .top, spacing: 8) {
            FlowLayout(spacing: 8, lineSpacing: 6) {
            Menu {
                Button("No folder") { model.move(to: nil) }
                if !model.folders.isEmpty { Divider() }
                ForEach(model.folders, id: \.self) { folder in
                    Button(folder) { model.move(to: folder) }
                }
            } label: {
                Label(
                    model.note.folder ?? "No folder",
                    systemImage: model.note.folder.map {
                        settings.document.folder(named: $0).symbol
                    } ?? "tray")
                    .font(.system(size: 12))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Menu {
                ForEach(settings.templates) { template in
                    Button(template.name) { model.apply(template) }
                }
            } label: {
                Label(model.note.style ?? "Style", systemImage: "text.alignleft")
                    .font(.system(size: 12))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Shape this note with a template")

            ForEach(model.note.tags, id: \.self) { tag in
                TagChip(tag: tag) { model.note.tags.removeAll { $0 == tag } }
            }

            TextField("Add tag", text: $newTag)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .frame(width: 80)
                .onSubmit(addTag)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Out at the end, away from the controls that are used while writing. Command
            // and Delete is what the Finder uses for the same move, and this is the same
            // move: the file goes to the vault's trash, where it can be fetched back.
            Button(role: .destructive) {
                model.delete([model.note])
            } label: {
                Image(systemName: "trash").font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .keyboardShortcut(.delete, modifiers: .command)
            .help("Delete this note. It moves to the vault's trash folder.")
            .accessibilityLabel("Delete note")
        }
    }

    private func addTag() {
        model.note.tags = NoteTagging.adding(newTag, to: model.note.tags)
        newTag = ""
    }

    /// Something worth knowing that is not a failure, said once and dismissible.
    ///
    /// Its own banner rather than reusing the problem one, because a recording that
    /// stopped itself when the call ended is the thing working. An orange warning
    /// triangle would say the opposite.
    private func noticeBanner(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 12))
            Text(text).font(.system(size: 12))
            Spacer(minLength: 8)
            Button {
                model.notice = nil
            } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowRadius)
                .fill(Color.accentColor.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.rowRadius)
                        .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)))
    }

    /// A failure, said once, and dismissible. This is the one thing the old footer status
    /// line carried that could not move onto the record button, because it has to outlive
    /// the state that produced it.
    private func problemBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
            Text(text).font(.caption)
            Spacer()
            Button {
                model.problem = nil
            } label: {
                Image(systemName: "xmark").font(.system(size: 9))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowRadius).fill(Color.orange.opacity(0.1)))
        .padding(.horizontal, 28)
        .padding(.top, 10)
    }

    private var tabBar: some View {
        HStack(spacing: 22) {
            ForEach(NoteTab.allCases) { item in
                let selected = tab == item
                Button {
                    // Recorded at the press, not at the draw. "Summary is broken" has two
                    // very different causes with the same appearance: a tab that was never
                    // selected, and one that was selected and then failed to render. Only
                    // a line here can tell them apart, and the drawing's own line cannot:
                    // it is missing in both cases.
                    Log.event("note.tab", ["picked": item.rawValue])
                    tab = item
                } label: {
                    VStack(spacing: 6) {
                        Text(item.rawValue)
                            .font(.system(size: 14, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                        // The underline is the indicator, kept in place when inactive so
                        // the row does not shift as you switch.
                        Rectangle()
                            .fill(selected ? Color.primary : Color.clear)
                            .frame(height: 2)
                    }
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
            Spacer()
        }
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .thoughts:
            ZStack(alignment: .topLeading) {
                if model.note.thoughts.isEmpty {
                    Text("Write your notes here. Type / for headings and lists.")
                        .font(.system(size: 14))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8).padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                MarkdownEditor(text: $model.note.thoughts, handle: editor)
                    // Bold and italic where every Mac app puts them. The buttons would be
                    // a formatting bar this window does not have room for; the shortcuts
                    // are what people reach for anyway.
                    .background {
                        VStack {
                            Button("") { editor.emphasise?("**") }
                                .keyboardShortcut("b", modifiers: .command)
                            Button("") { editor.emphasise?("*") }
                                .keyboardShortcut("i", modifiers: .command)
                            Button("") { editor.link?() }
                                .keyboardShortcut("k", modifiers: .command)
                            Button("") { editor.unlink?() }
                                .keyboardShortcut("k", modifiers: [.command, .shift])
                        }
                        .opacity(0)
                    }
                    // Told to fill. A representable wrapping a scroll view has no size of
                    // its own to offer, and a ZStack will happily give it none.
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .transcript:
            if model.note.transcript.isEmpty {
                Text("Start recording and what this Mac hears will be transcribed here.")
                    .font(.system(size: 14)).foregroundStyle(.tertiary)
                    .padding(.top, 8)
            } else {
                ScrollView {
                    Text(model.note.transcript)
                        .font(.system(size: 14))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        case .summary:
            summaryTab
        }
    }

    /// Reports what the summary tab's own content asks for, before anything tells it to
    /// fill. The outer measurement cannot tell a view demanding 1549 points from one
    /// handed 1549 by its parent, and those have opposite fixes.
    @ViewBuilder private func emptyStateMeasured<Content: View>(
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        content()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                Log.event("summary.body.size", [
                    "w": "\(Int(size.width))", "h": "\(Int(size.height))",
                ])
            }
    }

    @ViewBuilder private var summaryTab: some View {
        let _ = Log.event("summary.tab", [
            "checked": "\(model.hasCheckedSummariser)",
            "unavailable": model.summariserUnavailableReason ?? "-",
            "summary": "\(model.note.summary.count)",
            "canSummarise": "\(model.canSummarise)",
        ])
        if !model.hasCheckedSummariser {
            Text("Checking…").font(.callout).foregroundStyle(.tertiary).padding(.top, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if let reason = model.summariserUnavailableReason {
            // Said plainly rather than leaving a button that does nothing.
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Summaries are unavailable").font(.system(size: 15, weight: .semibold))
                    Text(reason).font(.callout).foregroundStyle(.secondary)
                }
                .padding(.top, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if model.note.summary.isEmpty {
            // In a scroll view, like the branch that renders a finished summary.
            //
            // That branch has one and never misbehaves; this one had none and drove the
            // note's detail to 1764 points inside a 660 point window, pushing the title,
            // the tabs and the sidebar off screen. Which view demanded that height was
            // never established: the same content measures 103 points on its own, and
            // three guesses at the culprit were each disproved by measuring. A scroll view
            // makes the question moot, because it accepts whatever height it is offered
            // and never asks for more, which is why the other branch was always fine.
            ScrollView {
            emptyStateMeasured {
            VStack(alignment: .leading, spacing: 12) {
                Text("Turn this note into a finished piece: an overview, the key points, what was decided, and who is doing what.")
                    .font(.system(size: 14)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(model.isSummarising ? "Writing…" : "Write summary") {
                    model.generateSummary()
                }
                .buttonStyle(PrimaryPill())
                .disabled(!model.canSummarise)
                Text("Runs on this Mac. Nothing is uploaded.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ScrollView {
                    // Rendered, not raw: this is the deliverable, not a source file.
                    //
                    // Parsed as Markdown rather than handed to LocalizedStringKey. That
                    // type treats its contents as a format string, so a summary containing
                    // a percent sign, which a model writing about numbers will produce
                    // sooner or later, is an undefined format specifier applied to data
                    // this app does not control. Plain text is the fallback, because a
                    // summary that renders without its bullets is still readable, and one
                    // that does not render at all is not.
                    SummaryText(markdown: model.note.summary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                HStack(spacing: 10) {
                    Button(model.isSummarising ? "Writing…" : "Rewrite") {
                        model.generateSummary()
                    }
                    .disabled(!model.canSummarise)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.note.summary, forType: .string)
                    }
                }
            }
            .padding(.top, 8)
        }
    }

}

/// The record control: a dot that pulses while capturing, in a pill.
/// The record button, which is also where the note says what it is doing.
///
/// One control rather than a button and a status line. While it is working the label is
/// the work, so there is nothing else on screen to find and nothing to read twice.
private struct RecordPill: View {
    let phase: NotePhase
    let level: Float
    let toggle: () -> Void

    private var isRecording: Bool { phase == .recording }
    private var isBusy: Bool { phase == .transcribing || phase == .summarising }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                ZStack {
                    if isRecording {
                        Circle()
                            .fill(Color.red.opacity(0.35))
                            .frame(width: 11, height: 11)
                            // Driven by the captured level, so it moves with real sound
                            // rather than on a timer that would look alive while silent.
                            .scaleEffect(1 + CGFloat(min(level, 1)) * 1.2)
                            .animation(.easeOut(duration: 0.12), value: level)
                    }
                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.6)
                            .frame(width: 11, height: 11)
                    } else {
                        // Red at rest as well. A record control is red everywhere else on a
                        // Mac; green read as "connected", and the state is already carried by
                        // the label, the pulse and the stop shortcut.
                        Circle()
                            .fill(Color.red)
                            .frame(width: 11, height: 11)
                    }
                }
                Text(phase.label)
                    .font(.system(size: 14, weight: .medium))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(
                Capsule().fill(.background)
                    .overlay(Capsule().strokeBorder(.quaternary, lineWidth: 1))
            )
            // The pill fits its label. It used to hold a width wide enough for
            // "Transcribing\u{2026}", which left "Record" sitting in a box with an inch of
            // nothing after it. The width was held to stop the button jumping between
            // phases, so the jump is animated away instead. Applied after the background
            // so the capsule resizes with the label rather than snapping under it.
            .animation(.easeInOut(duration: 0.2), value: phase)
        }
        .buttonStyle(.plain)
        .disabled(!phase.acceptsPress)
        .keyboardShortcut("r", modifiers: [.command])
        .help(isRecording ? "Stop recording" : "Record this Mac's audio")
    }
}

private struct TagChip: View {
    let tag: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            // One line, at the width the word needs. Without this a narrow row takes its
            // space back out of the chips, and a chip gives it up a character at a time:
            // `#sdgds` came out stacked vertically, six lines tall.
            Text("#\(tag)").font(.system(size: 11)).lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove tag \(tag)")
            .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .fixedSize()
        .background(Capsule().fill(Theme.inset).overlay(Capsule().strokeBorder(Theme.hairline)))
    }
}


/// Reports the window's own frame whenever it changes.
///
/// A SwiftUI view can ask for a size the window then adopts. When that size is larger than
/// the screen, what is left on screen is the window's top corner: a strip of sidebar and a
/// field of nothing, which is indistinguishable from a view that failed to draw.
private struct WindowWatcher: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = Reporter()
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    final class Reporter: NSView {
        private var last: NSRect = .zero

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        override func layout() {
            super.layout()
            report()
        }

        private func report() {
            guard let frame = window?.frame, frame != last else { return }
            last = frame
            let screen = window?.screen?.visibleFrame.height ?? 0
            Log.event("window.size", [
                "w": "\(Int(frame.width))", "h": "\(Int(frame.height))",
                "screen": "\(Int(screen))",
                "taller": "\(frame.height > screen)",
            ])
        }
    }
}
