import ActivityKit
import AVFoundation
import AudioCapture
import Foundation
import Intelligence
import MurmurCore
import SpeechCore
import SwiftUI
import Vault

/// What the note is doing, shown on the record button rather than in a status line.
enum NotePhase: Equatable {
    case idle
    case recording
    case paused
    case transcribing
    case summarising

    var label: String {
        switch self {
        case .idle: "Record"
        case .recording: "Recording"
        case .paused: "Paused"
        case .transcribing: "Transcribing\u{2026}"
        case .summarising: "Summarising\u{2026}"
        }
    }

    /// Pressing the button stops the take, whether it is running or paused.
    var acceptsPress: Bool { self == .idle || self == .recording || self == .paused }
}

/// The phone's notetaker.
///
/// Its own type rather than the Mac's `NotetakerModel`, which is built around a CoreAudio
/// process tap that does not exist here. Everything below the UI is the same code: the
/// same vault format, the same Parakeet model, the same summariser.
@MainActor
final class PhoneNotesModel: ObservableObject {
    @Published var note = Note()
    @Published private(set) var notes: [Note] = []
    @Published private(set) var folders: [String] = []
    @Published private(set) var phase: NotePhase = .idle
    @Published private(set) var level: Float = 0
    @Published var problem: String?

    /// Whether the speech model is still being fetched. It is 451MB, so the first launch
    /// is a download and saying nothing about it would look like a hang.
    @Published private(set) var isPreparingModel = false
    @Published private(set) var modelReady = false

    @Published private(set) var isSummarising = false
    @Published private(set) var summariserUnavailableReason: String?
    @Published private(set) var hasCheckedSummariser = false

    /// True while a take is open, paused or not: both end by pressing stop.
    var isRecording: Bool { phase == .recording || phase == .paused }

    var root: URL = VaultLocation.container { didSet { refresh() } }

    private var recorder: MicRecorder?
    /// The lock screen and Dynamic Island's view of this recording, while one is running.
    ///
    /// The id rather than the `Activity` itself. `update` and `end` are `@concurrent`, and
    /// an `Activity` held in main-actor state cannot be handed to them: strict concurrency
    /// rejects sending a main-actor-isolated value into a concurrent method. An id is a
    /// plain string, so it travels freely, and the activity is looked up again on the
    /// other side from `Activity.activities`.
    private var activityID: String?
    private let transcriber = ParakeetTranscriber(version: .englishOnly)
    private let summarizer = FoundationModelsSummarizer()
    private var autosave: Task<Void, Never>?

    private var writer: NoteWriter { NoteWriter(root: root) }

    // MARK: - The list

    func refresh() {
        let writer = self.writer
        let library = TemplateStore(root: root)
        Task {
            notes = await writer.list()
            folders = await writer.folderNames()
            // Seeded only when the folder is absent, which on a shared vault means the
            // Mac has not been here yet. A phone-first user still gets a starting set.
            await Log.attempt("templates.seed") {
                try await library.seedIfMissing(with: NoteTemplate.defaults)
            }
            templates = await library.list()
        }
    }

    func newNote(template: NoteTemplate? = nil, folder: String? = nil, tags: [String] = []) {
        guard !isRecording else {
            problem = "Stop the recording first, or its transcript will land in the wrong note."
            return
        }
        note = Note(
            thoughts: template?.body ?? "", tags: tags, style: template?.name, folder: folder)
        phase = .idle
        problem = nil
    }

    /// Shapes the open note with a template.
    ///
    /// Adds rather than replaces, for the same reason as on the Mac: a style picked
    /// halfway through a meeting arrives when there is already typing in the note.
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

    /// The shapes a note can start in, read from the vault so the Mac's edits arrive here.
    @Published private(set) var templates: [NoteTemplate] = []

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

    /// Adds tags typed as a comma-separated list, without duplicating what is there.
    func addTags(_ raw: String) {
        for tag in NoteWriter.tags(from: raw) where !note.tags.contains(where: {
            $0.caseInsensitiveCompare(tag) == .orderedSame
        }) {
            note.tags.append(tag)
        }
    }

    func removeTag(_ tag: String) {
        note.tags.removeAll { $0 == tag }
    }

    func open(_ note: Note) {
        guard !isRecording else { return }
        self.note = note
        phase = .idle
        problem = nil
    }

    /// Moves notes to the vault's trash folder. Not a destruction; see `NoteWriter.delete`.
    func delete(_ notes: [Note]) {
        // The same rule the Mac uses. A note being recorded into is where the transcript
        // is about to land, and swiping it away mid-take would leave the recorder with
        // nowhere to put what it heard.
        let doomed = NoteDeletion.allowed(notes, recording: isRecording ? note : nil)
        if !NoteDeletion.refused(notes, recording: isRecording ? note : nil).isEmpty {
            problem = "Stop the recording first. \(note.displayTitle) is still being written."
        }
        guard !doomed.isEmpty else { return }
        let writer = self.writer
        let openID = note.id
        Task {
            for note in doomed {
                do {
                    try await writer.delete(note)
                    // If the note being edited was one of them, the editor is holding a
                    // note whose file is gone. Left alone, its next autosave would write
                    // it straight back.
                    if note.id == openID { autosaveOff() }
                } catch {
                    problem = "Could not delete. \(error.localizedDescription)"
                }
            }
            refresh()
        }
    }

    /// Stops the pending autosave and forgets where the note lived.
    private func autosaveOff() {
        autosave?.cancel()
        note = Note()
    }

    func move(to folder: String?) {
        note.folder = folder
        save()
    }

    // MARK: - The model

    /// Fetches the speech model, once.
    ///
    /// Started when the app opens rather than when recording starts, because the first
    /// fetch is a large download and discovering that at the moment a meeting begins is
    /// the worst possible time.
    func prepareModel() {
        guard !isPreparingModel, !modelReady else { return }
        isPreparingModel = true
        Task {
            do {
                try await transcriber.prewarm()
                modelReady = true
            } catch {
                problem = "The speech model could not be loaded. \(error.localizedDescription)"
            }
            isPreparingModel = false
        }
    }

    // MARK: - Recording

    func toggleRecording() {
        guard phase.acceptsPress else { return }
        Task { isRecording ? await stop() : await start() }
    }

    private func start() async {
        guard await Self.microphoneGranted() else {
            problem = "Murmur needs the microphone. Turn it on in Settings, under Murmur."
            return
        }
        let recorder = MicRecorder()
        self.recorder = recorder
        do {
            problem = nil
            try await recorder.start { [weak self] level in
                Task { @MainActor in self?.level = level }
            }
            phase = .recording
            startActivity()
            // Claimed while recording and given back in `stop`, so a button pressed on a
            // Live Activity that has already ended reaches nothing.
            RecordingControl.shared.register { [weak self] in self?.togglePause() }
        } catch {
            self.recorder = nil
            phase = .idle
            problem = "Could not start recording. \(error.localizedDescription)"
        }
    }

    /// Keeps the microphone open and stops keeping what it hears.
    func togglePause() {
        guard phase == .recording || phase == .paused else { return }
        let pausing = phase == .recording
        phase = pausing ? .paused : .recording
        if pausing { level = 0 }
        let recorder = self.recorder
        Task {
            await recorder?.setPaused(pausing)
            await updateActivity(pausing ? .paused : .recording, pausedAt: pausing ? Date() : nil)
        }
    }

    private func stop() async {
        RecordingControl.shared.deregister()
        level = 0
        phase = .transcribing
        await updateActivity(.transcribing, pausedAt: nil)
        guard let recorder else { phase = .idle; await endActivity(); return }
        let samples = await recorder.stop()
        self.recorder = nil

        var transcribed = false
        guard !samples.isEmpty else {
            phase = .idle
            await endActivity()
            problem = "Nothing was recorded."
            return
        }
        do {
            let result = try await transcriber.transcribe(samples)
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                problem = "Recorded, but no speech was recognised."
            } else {
                // Appended: one note can hold several recorded stretches.
                note.transcript += note.transcript.isEmpty ? text : "\n\n\(text)"
                transcribed = true
            }
        } catch {
            problem = "Could not transcribe. \(error.localizedDescription)"
        }
        phase = .idle
        await endActivity()
        save()

        // A recording that just ended has a natural finish, and writing the summary is the
        // whole reason it was recorded. On the Mac this waits to be asked, because a note
        // typed by hand may be mid-thought; a recording that has stopped is not.
        if transcribed { generateSummary(namingIfUntitled: true) }
    }

    /// iOS asks once, and the answer lives in Settings afterwards.
    private static func microphoneGranted() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default:
            return await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
            }
        }
    }

    // MARK: - Live Activity

    /// Puts the recording on the lock screen and in the Dynamic Island.
    ///
    /// Failure here is deliberately silent. The activity is a courtesy; a recording that
    /// works but is not shown on the lock screen is a far better outcome than refusing to
    /// record because the user turned Live Activities off.
    private func startActivity() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, activityID == nil else { return }
        let state = RecordingAttributes.ContentState(
            startedAt: Date(), pausedAt: nil, phase: .recording)
        activityID = try? Activity.request(
            attributes: RecordingAttributes(noteTitle: note.displayTitle),
            content: .init(state: state, staleDate: nil)
        ).id
    }

    private func updateActivity(
        _ phase: RecordingAttributes.ContentState.Phase, pausedAt: Date? = nil
    ) async {
        guard let activityID else { return }
        await Self.update(activityID, to: phase, pausedAt: pausedAt)
    }

    private func endActivity() async {
        guard let activityID else { return }
        self.activityID = nil
        await Self.end(activityID)
    }

    /// Nonisolated on purpose: the activity is found here rather than carried in, so it
    /// belongs to this function's own isolation region and can be passed on.
    private nonisolated static func activity(_ id: String) -> Activity<RecordingAttributes>? {
        Activity<RecordingAttributes>.activities.first { $0.id == id }
    }

    private nonisolated static func update(
        _ id: String, to phase: RecordingAttributes.ContentState.Phase, pausedAt: Date?
    ) async {
        guard let activity = activity(id) else { return }
        let previous = activity.content.state

        // Resuming pushes the start forward by however long the pause lasted, so the
        // clock counts recorded audio rather than wall time. Without this it freezes
        // during the pause and then jumps, claiming minutes that were thrown away.
        var startedAt = previous.startedAt
        if phase == .recording, let wasPausedAt = previous.pausedAt {
            startedAt = startedAt.addingTimeInterval(Date().timeIntervalSince(wasPausedAt))
        }

        let state = RecordingAttributes.ContentState(
            startedAt: startedAt, pausedAt: pausedAt, phase: phase)
        await activity.update(.init(state: state, staleDate: nil))
    }

    private nonisolated static func end(_ id: String) async {
        guard let activity = activity(id) else { return }
        // Dismissed immediately rather than left to linger: the recording is over, and an
        // activity still sitting on the lock screen would say it was not.
        await activity.end(nil, dismissalPolicy: .immediate)
    }

    // MARK: - Summary

    var canSummarise: Bool {
        !isSummarising
            && summariserUnavailableReason == nil
            && !(note.thoughts.isEmpty && note.transcript.isEmpty)
    }

    func checkSummariser() {
        guard !hasCheckedSummariser else { return }
        hasCheckedSummariser = true
        summariserUnavailableReason = summarizer.unavailableReason
    }

    /// Writes the summary, and names the note when it has no name of its own.
    ///
    /// `namingIfUntitled` is only true for the automatic pass after a recording. Pressing
    /// Summarise on a note you titled yourself must never rename it.
    func generateSummary(namingIfUntitled: Bool = false) {
        guard canSummarise else { return }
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

                if namingIfUntitled, self.note.title.trimmingCharacters(
                    in: .whitespacesAndNewlines).isEmpty {
                    // Failing to name it is not a failure worth reporting. The summary
                    // arrived, and "Untitled note" is a workable name.
                    if let suggested = try? await summarizer.suggestTitle(
                        thoughts: note.thoughts, transcript: note.transcript) {
                        self.note.title = suggested
                    }
                }
                save()
            } catch {
                problem = error.localizedDescription
            }
            isSummarising = false
            phase = .idle
        }
    }

    // MARK: - Saving

    /// Debounced, so a note is written once the typing pauses rather than per keystroke.
    func noteEdited() {
        autosave?.cancel()
        guard note.hasContent else { return }
        autosave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    func closeNote() {
        autosave?.cancel()
        if note.hasContent { save() }
    }

    func save() {
        let saving = self.note
        let writer = self.writer
        Task {
            do {
                let url = try await writer.save(saving)
                if self.note.startedAt == saving.startedAt, self.note.fileURL != url {
                    self.note.fileURL = url
                }
                refresh()
            } catch {
                problem = "Could not save. \(error.localizedDescription)"
            }
        }
    }
}
