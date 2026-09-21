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
    case transcribing
    case summarising

    var label: String {
        switch self {
        case .idle: "Record"
        case .recording: "Recording"
        case .transcribing: "Transcribing\u{2026}"
        case .summarising: "Summarising\u{2026}"
        }
    }

    var acceptsPress: Bool { self == .idle || self == .recording }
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

    var isRecording: Bool { phase == .recording }

    var root: URL = VaultLocation.container { didSet { refresh() } }

    private var recorder: MicRecorder?
    private let transcriber = ParakeetTranscriber(version: .englishOnly)
    private let summarizer = FoundationModelsSummarizer()
    private var autosave: Task<Void, Never>?

    private var writer: NoteWriter { NoteWriter(root: root) }

    // MARK: - The list

    func refresh() {
        let writer = self.writer
        Task {
            notes = await writer.list()
            folders = await writer.folderNames()
        }
    }

    func newNote(folder: String? = nil) {
        guard !isRecording else {
            problem = "Stop the recording first, or its transcript will land in the wrong note."
            return
        }
        note = Note(folder: folder)
        phase = .idle
        problem = nil
    }

    func open(_ note: Note) {
        guard !isRecording else { return }
        self.note = note
        phase = .idle
        problem = nil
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
        } catch {
            self.recorder = nil
            phase = .idle
            problem = "Could not start recording. \(error.localizedDescription)"
        }
    }

    private func stop() async {
        level = 0
        phase = .transcribing
        guard let recorder else { phase = .idle; return }
        let samples = await recorder.stop()
        self.recorder = nil

        guard !samples.isEmpty else {
            phase = .idle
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
            }
        } catch {
            problem = "Could not transcribe. \(error.localizedDescription)"
        }
        phase = .idle
        save()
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

    func generateSummary() {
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
