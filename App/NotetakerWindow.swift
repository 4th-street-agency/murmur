import AudioCapture
import CalendarKit
import Dictation
import Intelligence
import MurmurCore
import MurmurCore
import SpeechCore
import SwiftUI
import Vault

/// Drives one note: the text you type, and the audio this Mac hears.
@MainActor
final class NotetakerModel: ObservableObject {
    @Published var note = Note()
    @Published private(set) var notes: [Note] = []
    @Published var isEditing = false
    @Published private(set) var isRecording = false
    @Published private(set) var status = "Ready"
    @Published private(set) var level: Float = 0

    /// Set from settings, so a changed folder or microphone choice applies to the next
    /// recording without relaunching the app.
    var vaultRoot: URL = DictationSettings.defaultVaultRoot { didSet { refresh() } }
    var includesMicrophone = true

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

    private var recorder: SystemAudioRecorder?
    private let transcriber: Transcriber
    private let summarizer = FoundationModelsSummarizer()

    init(transcriber: Transcriber = ParakeetTranscriber(version: .englishOnly)) {
        self.transcriber = transcriber
    }

    private var writer: NoteWriter { NoteWriter(root: vaultRoot) }

    func refresh() {
        let writer = self.writer
        Task { notes = await writer.list() }
    }

    func newNote(template: NoteTemplate? = nil) {
        note = Note(thoughts: template?.body ?? "")
        startedFromMeeting = false
        isEditing = true
        status = "Ready"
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
        note = seeded
        startedFromMeeting = true
        isEditing = true
        status = "Started from your calendar"
    }

    func open(_ note: Note) {
        guard !isRecording else { return }
        self.note = note
        startedFromMeeting = false
        isEditing = true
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
                save()
                if startedFromMeeting, summarizer.isAvailable {
                    generateSummary()
                    return
                }
            }
        } catch {
            status = "Could not transcribe. \(error.localizedDescription)"
        }
        save()
    }

    var canSummarise: Bool {
        !isSummarising
            && summariserUnavailableReason == nil
            && !(note.thoughts.isEmpty && note.transcript.isEmpty)
    }

    /// Works out whether summaries are possible, away from any view.
    func checkSummariser() {
        guard !hasCheckedSummariser else { return }
        hasCheckedSummariser = true
        summariserUnavailableReason = summarizer.unavailableReason
    }

    /// Writes the deliverable from the thoughts and the transcript together.
    func generateSummary() {
        guard canSummarise else { return }
        isSummarising = true
        status = "Writing the summary…"
        let note = self.note
        Task {
            do {
                let summary = try await summarizer.summarise(
                    title: note.displayTitle,
                    thoughts: note.thoughts,
                    transcript: note.transcript
                )
                self.note.summary = summary
                status = "Summary ready"
                save()
            } catch {
                status = error.localizedDescription
            }
            isSummarising = false
        }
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
        Group {
            if model.isEditing {
                NoteDetail(model: model)
            } else {
                NoteList(settings: settings, model: model)
            }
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
}

// MARK: - List

private struct NoteList: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: NotetakerModel

    var body: some View {
        PaneCanvas {
            PaneHeader(title: "Notetaker") {
                // A menu rather than a button: choosing the shape of a note is a decision
                // worth making before the meeting starts, not while someone is talking.
                Menu {
                    ForEach(settings.document.noteTemplates) { template in
                        Button(template.name) { model.newNote(template: template) }
                    }
                } label: {
                    Label("New note", systemImage: "plus")
                } primaryAction: {
                    model.newNote(template: NoteTemplate.blank)
                }
                .menuStyle(.button)
                .buttonStyle(PrimaryPill())
                .menuIndicator(.visible)
                .fixedSize()
            }

            if model.notes.isEmpty {
                Text("No notes yet. Start one, or open a meeting from your calendar.")
                    .font(.callout).foregroundStyle(.tertiary)
            } else {
                ForEach(grouped, id: \.0) { day, notes in
                    Text(day.uppercased())
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    BorderedList {
                        ForEach(Array(notes.enumerated()), id: \.element.startedAt) { index, note in
                            VStack(spacing: 0) {
                                NoteRow(note: note) { model.open(note) }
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

    private var grouped: [(String, [Note])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: model.notes) { note -> String in
            if calendar.isDateInToday(note.startedAt) { return "Today" }
            if calendar.isDateInYesterday(note.startedAt) { return "Yesterday" }
            return note.startedAt.formatted(.dateTime.weekday(.abbreviated).month().day())
        }
        return groups
            .sorted { ($0.value.first?.startedAt ?? .distantPast) > ($1.value.first?.startedAt ?? .distantPast) }
            .map { ($0.key, $0.value) }
    }
}

private struct NoteRow: View {
    let note: Note
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: note.transcript.isEmpty ? "doc.text" : "waveform")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.displayTitle).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    Text(note.startedAt, format: .dateTime.hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
    @ObservedObject var model: NotetakerModel
    @State private var tab: NoteTab = .thoughts

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Recording sits up here with the back button, not in the footer. It is the
            // one control on this screen with a deadline attached: a meeting starts
            // whether or not you found the button. The footer is where saving and
            // revealing live, and those can wait.
            HStack(spacing: 12) {
                Button {
                    model.save()
                    model.isEditing = false
                } label: {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 24)
                }
                .buttonStyle(.bordered)
                .help("Back to your notes")

                Spacer()

                RecordPill(isRecording: model.isRecording, level: model.level) {
                    model.toggleRecording()
                }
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
                .onSubmit { model.save() }

            tabBar.padding(.horizontal, 28).padding(.top, 20)
            Divider()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 28)
                .padding(.top, 16)
                .task { model.checkSummariser() }

            bottomBar
        }
    }

    private var tabBar: some View {
        HStack(spacing: 22) {
            ForEach(NoteTab.allCases) { item in
                let selected = tab == item
                Button {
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
                    Text("Write your notes here. Markdown works.")
                        .font(.system(size: 14))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8).padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $model.note.thoughts)
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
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

    @ViewBuilder private var summaryTab: some View {
        if !model.hasCheckedSummariser {
            Text("Checking…").font(.callout).foregroundStyle(.tertiary).padding(.top, 8)
        } else if let reason = model.summariserUnavailableReason {
            // Said plainly rather than leaving a button that does nothing.
            VStack(alignment: .leading, spacing: 8) {
                Text("Summaries are unavailable").font(.system(size: 15, weight: .semibold))
                Text(reason).font(.callout).foregroundStyle(.secondary)
            }
            .padding(.top, 8)
        } else if model.note.summary.isEmpty {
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

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Text(model.status).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Reveal") { model.reveal() }.buttonStyle(.link).font(.caption)
            Button("Save") { model.save() }.keyboardShortcut("s", modifiers: [.command])
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 14)
    }
}

/// The record control: a dot that pulses while capturing, in a pill.
private struct RecordPill: View {
    let isRecording: Bool
    let level: Float
    let toggle: () -> Void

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
                    Circle()
                        .fill(isRecording ? Color.red : Color.green)
                        .frame(width: 11, height: 11)
                }
                Text(isRecording ? "Stop" : "Start")
                    .font(.system(size: 14, weight: .medium))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(
                Capsule().fill(.background)
                    .overlay(Capsule().strokeBorder(.quaternary, lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
        .keyboardShortcut("r", modifiers: [.command])
    }
}

/// A generated summary, rendered as blocks.
///
/// Headings are handled a line at a time rather than by handing the whole string to
/// `AttributedString`'s full Markdown parser. That parser collapses the blank lines
/// between sections, and the blank lines are most of a summary's shape. Each line is
/// parsed for *inline* Markdown only, and its own prefix chooses the font.
///
/// Nothing here goes near `LocalizedStringKey`, which treats its contents as a format
/// string. Model output is data, and a percent sign in data is not a format specifier.
struct SummaryText: View {
    let markdown: String

    private struct Block: Identifiable {
        let id: Int
        let text: AttributedString
        let font: Font
        let topPadding: CGFloat
        let leadingPadding: CGFloat
    }

    /// Inline Markdown when it parses, the line itself when it does not.
    ///
    /// A summary that renders without its bold is still readable. One that renders as
    /// nothing is not, so parse failure falls back to the text rather than to empty.
    private static func inline(_ line: String) -> AttributedString {
        (try? AttributedString(
            markdown: line,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(line)
    }

    private var blocks: [Block] {
        var out: [Block] = []
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let isFirst = out.isEmpty

            if let body = line.dropPrefix("### ") {
                out.append(Block(id: out.count, text: Self.inline(String(body)),
                                 font: .system(size: 14, weight: .semibold),
                                 topPadding: isFirst ? 0 : 16, leadingPadding: 0))
            } else if let body = line.dropPrefix("## ") {
                out.append(Block(id: out.count, text: Self.inline(String(body)),
                                 font: .system(size: 16, weight: .semibold),
                                 topPadding: isFirst ? 0 : 18, leadingPadding: 0))
            } else if let body = line.dropPrefix("# ") {
                out.append(Block(id: out.count, text: Self.inline(String(body)),
                                 font: .system(size: 19, weight: .bold),
                                 topPadding: isFirst ? 0 : 20, leadingPadding: 0))
            } else if let body = line.dropPrefix("- ") ?? line.dropPrefix("* ") {
                var bullet = AttributedString("•   ")
                bullet.append(Self.inline(String(body)))
                out.append(Block(id: out.count, text: bullet,
                                 font: .system(size: 14),
                                 topPadding: 3, leadingPadding: 2))
            } else {
                out.append(Block(id: out.count, text: Self.inline(line),
                                 font: .system(size: 14),
                                 topPadding: isFirst ? 0 : 6, leadingPadding: 0))
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(blocks) { block in
                Text(block.text)
                    .font(block.font)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, block.topPadding)
                    .padding(.leading, block.leadingPadding)
            }
        }
    }
}

private extension String {
    /// The rest of the line when it starts with `prefix`, otherwise nil.
    func dropPrefix(_ prefix: String) -> Substring? {
        hasPrefix(prefix) ? dropFirst(prefix.count) : nil
    }
}
