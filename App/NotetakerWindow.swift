import AudioCapture
import CalendarKit
import Dictation
import MurmurCore
import SpeechCore
import SwiftUI
import Vault

/// Drives one note: the text you type, and the audio this Mac hears.
@MainActor
final class NotetakerModel: ObservableObject {
    @Published var note = Note()
    @Published private(set) var notes: [Note] = []
    @Published private(set) var isRecording = false
    @Published private(set) var status = "Ready"
    @Published private(set) var level: Float = 0

    /// Set from settings, so a changed folder or microphone choice applies to the next
    /// recording without relaunching the app.
    var vaultRoot: URL = DictationSettings.defaultVaultRoot { didSet { refresh() } }
    var includesMicrophone = true

    private var recorder: SystemAudioRecorder?
    private let transcriber: Transcriber

    init(transcriber: Transcriber = ParakeetTranscriber(version: .englishOnly)) {
        self.transcriber = transcriber
    }

    private var writer: NoteWriter { NoteWriter(root: vaultRoot) }

    func refresh() {
        let writer = self.writer
        Task { notes = await writer.list() }
    }

    func newNote() {
        note = Note()
        status = "Ready"
    }

    /// Begins a note for a meeting, titled and stamped with who is in it.
    ///
    /// The attendees go into the thoughts pane rather than a separate field, so the note
    /// stays a plain Markdown file with nothing hidden in a database.
    func startNote(from meeting: Meeting) {
        var seeded = Note(title: meeting.title, startedAt: Date())
        if !meeting.attendees.isEmpty {
            seeded.thoughts = "Attendees: " + meeting.attendees.joined(separator: ", ") + "\n\n"
        }
        note = seeded
        status = "Started from your calendar"
    }

    func open(_ note: Note) {
        guard !isRecording else { return }
        self.note = note
        status = "Opened"
    }

    func toggleRecording() {
        Task { isRecording ? await stop() : await start() }
    }

    private func start() async {
        let recorder = SystemAudioRecorder(includesMicrophone: includesMicrophone)
        self.recorder = recorder
        do {
            try await recorder.start { [weak self] level in
                Task { @MainActor in self?.level = level }
            }
            isRecording = true
            status = includesMicrophone
                ? "Recording this device and your microphone"
                : "Recording this device's audio"
        } catch {
            self.recorder = nil
            status = "Could not start recording. \(error.localizedDescription)"
        }
    }

    private func stop() async {
        isRecording = false
        level = 0
        status = "Transcribing…"
        guard let recorder else { return }
        let samples = await recorder.stop()
        self.recorder = nil

        guard !samples.isEmpty else {
            status = "Nothing was captured. Was anything playing?"
            return
        }
        do {
            let result = try await transcriber.transcribe(samples)
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                status = "Captured audio, but no speech was recognised."
            } else {
                // Appended, not replaced: one note can hold several recorded stretches.
                note.transcript += note.transcript.isEmpty ? text : "\n\n\(text)"
                status = "Transcribed \(Int(samples.duration)) seconds"
            }
        } catch {
            status = "Could not transcribe. \(error.localizedDescription)"
        }
        save()
    }

    func save() {
        let note = self.note
        let writer = self.writer
        Task {
            do {
                _ = try await writer.save(note)
                if !isRecording { status = "Saved" }
                refresh()
            } catch {
                status = "Could not save. \(error.localizedDescription)"
            }
        }
    }

    func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([writer.url(for: note)])
    }
}

struct NotetakerPane: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: NotetakerModel

    var body: some View {
        HSplitView {
            noteList
            editor
        }
        .onAppear {
            model.vaultRoot = settings.vaultRoot
            model.includesMicrophone = settings.document.recordsMicrophoneInNotes
            model.refresh()
        }
        .onChange(of: settings.vaultRoot) { _, new in model.vaultRoot = new }
        .onChange(of: settings.document.recordsMicrophoneInNotes) { _, new in
            model.includesMicrophone = new
        }
    }

    private var noteList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("My notes").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    model.newNote()
                } label: {
                    Label("New note", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .help("Start a new note")
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Divider()

            if model.notes.isEmpty {
                Text("No notes yet.")
                    .font(.callout).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(14)
            } else {
                List(model.notes, id: \.startedAt) { note in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.displayTitle).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Text(note.startedAt, format: .dateTime.month().day().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                    .onTapGesture { model.open(note) }
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 220, idealWidth: 260, maxWidth: 340)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                TextField("Untitled note", text: $model.note.title)
                    .textFieldStyle(.plain)
                    // A serif title, so a note reads as a document rather than a form.
                    .font(.system(size: 22, weight: .semibold, design: .serif))
                    .onSubmit { model.save() }

                Spacer()

                if model.isRecording { LevelBar(level: model.level) }

                Button {
                    model.toggleRecording()
                } label: {
                    Label(
                        model.isRecording ? "Stop" : "Record",
                        systemImage: model.isRecording ? "stop.fill" : "record.circle"
                    )
                }
                .keyboardShortcut("r", modifiers: [.command])
                .tint(model.isRecording ? .red : .accentColor)
            }
            .padding(14)

            Divider()

            HSplitView {
                section("My thoughts") {
                    TextEditor(text: $model.note.thoughts)
                        .font(.system(size: 13, design: .monospaced))
                        .scrollContentBackground(.hidden)
                }
                section("Transcript") {
                    if model.note.transcript.isEmpty {
                        Text("What this Mac plays, and your microphone, will be transcribed here.")
                            .font(.system(size: 13)).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else {
                        ScrollView {
                            Text(model.note.transcript)
                                .font(.system(size: 13)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                }
            }

            Divider()

            HStack {
                Text(model.status).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Reveal note") { model.reveal() }.buttonStyle(.link).font(.caption)
                Button("Save") { model.save() }.keyboardShortcut("s", modifiers: [.command])
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
    }

    private func section<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            content()
        }
        .padding(12)
        .frame(minWidth: 260)
    }
}

/// Eight bars driven by the capture level, so it is visibly recording rather than just a
/// button that changed colour.
private struct LevelBar: View {
    let level: Float

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<8, id: \.self) { index in
                let threshold = Float(index + 1) / 8
                RoundedRectangle(cornerRadius: 1)
                    .fill(level >= threshold ? Color.red : Color.secondary.opacity(0.25))
                    .frame(width: 3, height: 4 + CGFloat(index) * 1.5)
            }
        }
        .frame(height: 18)
    }
}
