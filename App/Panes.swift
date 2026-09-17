import AudioCapture
import Dictation
import HotkeyEngine
import MurmurCore
import Refinery
import SwiftUI

// MARK: - Shared

/// A page heading, matching across every pane so the app reads as one thing.
struct PaneHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 26, weight: .semibold))
            if let subtitle {
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Two editable columns, used by both Dictionary and Snippets.
///
/// One component rather than two near-identical ones: they differ only in their labels and
/// which fields they read.
struct PairListEditor<Row: Identifiable & Equatable>: View {
    @Binding var rows: [Row]
    let leadingTitle: String
    let trailingTitle: String
    let leadingPrompt: String
    let trailingPrompt: String
    let leading: (Row) -> String
    let trailing: (Row) -> String
    let setLeading: (inout Row, String) -> Void
    let setTrailing: (inout Row, String) -> Void
    let makeNew: () -> Row

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(leadingTitle).frame(maxWidth: .infinity, alignment: .leading)
                Text(trailingTitle).frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 24)
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 6)

            if rows.isEmpty {
                Text("Nothing here yet. Add a row below.")
                    .font(.callout).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            } else {
                List {
                    ForEach($rows) { $row in
                        HStack(spacing: 8) {
                            TextField(leadingPrompt, text: Binding(
                                get: { leading(row) },
                                set: { setLeading(&row, $0) }
                            ))
                            TextField(trailingPrompt, text: Binding(
                                get: { trailing(row) },
                                set: { setTrailing(&row, $0) }
                            ))
                            Button {
                                rows.removeAll { $0.id == row.id }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove this row")
                        }
                        .textFieldStyle(.roundedBorder)
                    }
                }
                .listStyle(.inset)
            }

            Button {
                rows.append(makeNew())
            } label: {
                Label("Add", systemImage: "plus")
            }
            .padding(12)
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
    }
}

// MARK: - Dictation

struct DictationPane: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var delegate: AppDelegate

    private var microphone: AudioDevice? { AudioDevices.current() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PaneHeader(
                    title: "Dictation",
                    subtitle: "Hold the trigger key, speak, and the words are typed where your cursor is."
                )

                GroupBox {
                    LabeledContent("Status") { Text(delegate.status) }
                    Divider()
                    LabeledContent("Microphone") {
                        if let microphone {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(microphone.name)
                                if AudioDevices.isDegraded(sampleRate: microphone.sampleRate) {
                                    // Named, not silently tolerated. A headset in its
                                    // hands-free profile transcribes noticeably worse and
                                    // the cause is invisible otherwise.
                                    Text("Low quality mode at \(Int(microphone.sampleRate / 1000))kHz. Recognition will be worse.")
                                        .font(.caption).foregroundStyle(.orange)
                                }
                            }
                        } else {
                            Text("None found")
                        }
                    }
                    Divider()
                    Toggle("Pause media while dictating", isOn: Binding(
                        get: { settings.document.pausesMediaDuringDictation },
                        set: { settings.document.pausesMediaDuringDictation = $0
                               delegate.pausesMedia = $0 }
                    ))
                }

                GroupBox("Your words") {
                    Text("Every take is written to a Markdown file you own, one per day.")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack {
                        Button("Open vault folder") {
                            NSWorkspace.shared.open(settings.vaultRoot)
                        }
                        Button("Grant Accessibility…") {
                            EventTapHotkeySource.requestAccessibilityPermission()
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(24)
        }
    }
}

// MARK: - Dictionary and Snippets

struct DictionaryPane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PaneHeader(
                title: "Dictionary",
                subtitle: "Words Murmur should always write a particular way. Matched whole, ignoring case."
            )
            PairListEditor(
                rows: $settings.document.refinery.vocabulary,
                leadingTitle: "Heard", trailingTitle: "Written",
                leadingPrompt: "murmur", trailingPrompt: "Murmur",
                leading: { $0.spoken }, trailing: { $0.written },
                setLeading: { $0.spoken = $1 }, setTrailing: { $0.written = $1 },
                makeNew: { VocabularyEntry(spoken: "", written: "") }
            )
        }
        .padding(24)
    }
}

struct SnippetsPane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PaneHeader(
                title: "Snippets",
                subtitle: "Say the cue and Murmur types the expansion. Cues match only as whole phrases."
            )
            PairListEditor(
                rows: $settings.document.refinery.snippets,
                leadingTitle: "Cue", trailingTitle: "Expands to",
                leadingPrompt: "my work email", trailingPrompt: "isaac@4thstreetagency.com",
                leading: { $0.cue }, trailing: { $0.expansion },
                setLeading: { $0.cue = $1 }, setTrailing: { $0.expansion = $1 },
                makeNew: { SnippetEntry(cue: "", expansion: "") }
            )
        }
        .padding(24)
    }
}

// MARK: - Settings

struct SettingsPane: View {
    @ObservedObject var settings: AppSettings
    @State private var newFiller = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PaneHeader(title: "Settings", subtitle: settings.needsRelaunchNotice)

                GroupBox("Folder") {
                    LabeledContent("Notes and takes") {
                        Text(settings.vaultRoot.path).lineLimit(1).truncationMode(.middle)
                    }
                    HStack {
                        Button("Choose…") { chooseFolder() }
                        Button("Open") { NSWorkspace.shared.open(settings.vaultRoot) }
                        Spacer()
                        Button("Reveal settings file") {
                            NSWorkspace.shared.activateFileViewerSelecting([settings.settingsFileURL])
                        }
                    }
                    .padding(.top, 4)
                }

                GroupBox("Microphone") {
                    Picker("Dictation input", selection: Binding(
                        get: { deviceSelection },
                        set: { settings.document.inputDevice =
                                $0.isEmpty ? .systemDefault : .specific(uid: $0) }
                    )) {
                        Text("System default").tag("")
                        ForEach(AudioDevices.inputs()) { device in
                            Text(device.name).tag(device.uid)
                        }
                    }
                    Divider()
                    Toggle("Record my microphone in notes", isOn: $settings.document.recordsMicrophoneInNotes)
                    Text("On for meetings, so a note captures both sides. Worth turning off when you are only listening: opening the microphone on a Bluetooth headset drops its playback to mono at half the rate while recording.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                GroupBox("Cleanup") {
                    Toggle("Remove filler words", isOn: $settings.document.refinery.removesFillers)
                    FillerEditor(fillers: $settings.document.refinery.fillers, draft: $newFiller)
                    Divider()
                    Toggle("Convert spoken numbers to figures",
                           isOn: $settings.document.refinery.appliesInverseTextNormalization)
                    Text("Turns \"two hundred and fifty dollars\" into \"$250\". Off by default, because it also turns spoken phone numbers and some addresses into the wrong thing.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(24)
        }
    }

    private var deviceSelection: String {
        if case .specific(let uid) = settings.document.inputDevice { return uid }
        return ""
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.vaultRoot
        panel.prompt = "Use this folder"
        if panel.runModal() == .OK, let url = panel.url { settings.vaultRoot = url }
    }
}

private struct FillerEditor: View {
    @Binding var fillers: [String]
    @Binding var draft: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Words that are also ordinary English are deliberately not here by default:
            // removing "like" or "so" changes meaning rather than tidying delivery.
            FlowRow(items: fillers) { filler in
                HStack(spacing: 4) {
                    Text(filler)
                    Button {
                        fillers.removeAll { $0 == filler }
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.caption2)
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color.secondary.opacity(0.15)))
            }
            HStack {
                TextField("Add a filler word", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add).disabled(trimmedDraft.isEmpty)
            }
        }
    }

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func add() {
        let word = trimmedDraft
        guard !word.isEmpty, !fillers.contains(word) else { return }
        fillers.append(word)
        draft = ""
    }
}

/// Wraps its items onto as many lines as it needs.
private struct FlowRow<Item: Hashable, Content: View>: View {
    let items: [Item]
    @ViewBuilder let content: (Item) -> Content

    var body: some View {
        // A plain grid keeps this simple; the list is short enough that exact packing
        // does not matter.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { content($0) }
        }
    }
}
