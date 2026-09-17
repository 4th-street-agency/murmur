import AudioCapture
import Dictation
import MurmurCore
import SpeechCore
import SwiftUI
import Vault

/// Drives one note: the text you type, and the audio the machine hears.
@MainActor
final class NotetakerModel: ObservableObject {
    @Published var note = Note()
    @Published private(set) var isRecording = false
    @Published private(set) var status = "Ready"
    @Published private(set) var level: Float = 0
    @Published private(set) var savedTo: URL?

    private let recorder = SystemAudioRecorder()
    private let transcriber: Transcriber
    private let writer: NoteWriter

    init(
        transcriber: Transcriber = ParakeetTranscriber(version: .englishOnly),
        writer: NoteWriter = NoteWriter(root: DictationSettings.defaultVaultRoot)
    ) {
        self.transcriber = transcriber
        self.writer = writer
    }

    func toggleRecording() {
        Task { isRecording ? await stop() : await start() }
    }

    private func start() async {
        do {
            try await recorder.start { [weak self] level in
                Task { @MainActor in self?.level = level }
            }
            isRecording = true
            status = "Recording this device's audio"
        } catch {
            status = "Could not start recording. \(error.localizedDescription)"
        }
    }

    private func stop() async {
        isRecording = false
        level = 0
        status = "Transcribing…"
        let samples = await recorder.stop()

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
                // Appended, not replaced: a note can hold several recorded stretches.
                note.transcript += note.transcript.isEmpty ? text : "\n\n\(text)"
                status = "Transcribed \(Int(samples.duration))s of audio"
            }
        } catch {
            status = "Could not transcribe. \(error.localizedDescription)"
        }
        save()
    }

    func save() {
        let note = self.note
        Task {
            do {
                let url = try await writer.save(note)
                savedTo = url
                if !isRecording { status = "Saved" }
            } catch {
                status = "Could not save. \(error.localizedDescription)"
            }
        }
    }

    func revealSavedNote() {
        guard let savedTo else { return }
        NSWorkspace.shared.activateFileViewerSelecting([savedTo])
    }
}

struct NotetakerWindow: View {
    @StateObject private var model = NotetakerModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            HSplitView {
                thoughts
                transcript
            }
            Divider()
            footer
        }
        .frame(minWidth: 760, minHeight: 480)
    }

    private var header: some View {
        HStack(spacing: 12) {
            TextField("Untitled note", text: $model.note.title)
                .textFieldStyle(.plain)
                .font(.system(size: 20, weight: .semibold))
                .onSubmit { model.save() }

            Spacer()

            if model.isRecording {
                // A live level, so it is obvious the capture is real and not just a
                // button that changed colour.
                LevelBar(level: model.level)
            }

            Button {
                model.toggleRecording()
            } label: {
                Label(
                    model.isRecording ? "Stop" : "Record device audio",
                    systemImage: model.isRecording ? "stop.fill" : "record.circle"
                )
            }
            .keyboardShortcut("r", modifiers: [.command])
        }
        .padding(14)
    }

    private var thoughts: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("My thoughts")
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $model.note.thoughts)
                .font(.system(size: 13, design: .monospaced))
                .scrollContentBackground(.hidden)
        }
        .padding(12)
        .frame(minWidth: 300)
    }

    private var transcript: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Transcript")
                .font(.caption).foregroundStyle(.secondary)
            if model.note.transcript.isEmpty {
                Text("What this Mac plays will be transcribed here.")
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    Text(model.note.transcript)
                        .font(.system(size: 13))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .padding(12)
        .frame(minWidth: 260)
    }

    private var footer: some View {
        HStack {
            Text(model.status).font(.caption).foregroundStyle(.secondary)
            Spacer()
            if model.savedTo != nil {
                Button("Reveal note") { model.revealSavedNote() }
                    .buttonStyle(.link).font(.caption)
            }
            Button("Save") { model.save() }
                .keyboardShortcut("s", modifiers: [.command])
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// Eight bars driven by the capture level.
private struct LevelBar: View {
    let level: Float

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<8, id: \.self) { index in
                let threshold = Float(index + 1) / 8
                RoundedRectangle(cornerRadius: 1)
                    .fill(level >= threshold ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(width: 3, height: 4 + CGFloat(index) * 1.5)
            }
        }
        .frame(height: 18)
    }
}
