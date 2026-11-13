import MarkdownKit
import MurmurCore
import SwiftUI
import Vault

private enum NoteTab: String, CaseIterable, Identifiable {
    case thoughts = "Notes"
    case transcript = "Transcript"
    case summary = "Summary"
    var id: String { rawValue }
}

/// One note. Title, three tabs, and a record button big enough to hit without looking.
struct NoteScreen: View {
    @ObservedObject var model: PhoneNotesModel
    @Environment(\.dismiss) private var dismiss
    @State private var tab: NoteTab = .thoughts
    @State private var newTag = ""
    @FocusState private var taggingFocused: Bool
    /// True while the note's keyboard is up, which is when the block bar belongs on
    /// screen and the record button does not: the keyboard is over it anyway.
    @State private var writing = false
    /// What the caret's line is, so the bar can show which block it is in.
    @State private var block = MarkdownBlock.all[0]
    /// True when the caret is in a link, so the bar offers to take it off.
    @State private var inLink = false
    /// Briefly, after the note is copied.
    @State private var copied = false
    @State private var editor = EditorHandle()

    var body: some View {
        VStack(spacing: 0) {
            TextField("Untitled note", text: $model.note.title, axis: .vertical)
                .font(.title2.weight(.semibold))
                .lineLimit(1...3)
                .padding(.horizontal, 16)
                .padding(.top, 8)

            filingRow.padding(.horizontal, 16).padding(.top, 8)

            if let problem = model.problem { banner(problem) }

            Picker("", selection: $tab) {
                ForEach(NoteTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 16)
        }
        // Above the keyboard rather than floating at the caret. A panel anchored to the
        // caret is a desktop idea: on a phone the caret is usually under the thumb and
        // half the screen is keyboard.
        .safeAreaInset(edge: .bottom) {
            if writing, tab == .thoughts {
                BlockBar(current: block, inLink: inLink) { editor.apply?($0) } emphasise: {
                    editor.emphasise?($0)
                } link: {
                    editor.link?($0)
                } unlink: {
                    editor.unlink?()
                }
            } else {
                recordBar
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // In the corner, because sending someone a note is something you do with the
            // whole note rather than with whatever the caret is near.
            ToolbarItem(placement: .topBarTrailing) {
                Button { copyNote() } label: {
                    Label(
                        "Copy note",
                        systemImage: copied ? "checkmark" : "document.on.document")
                }
            }
        }
        .onChange(of: model.note) { _, _ in model.noteEdited() }
        .onDisappear { model.closeNote() }
        .task { model.checkSummariser() }
    }

    /// Puts the note on the pasteboard as Markdown, ready to paste into a message.
    ///
    /// Without the front matter the vault keeps, which is how this app finds a note again
    /// and is clutter to anyone being sent one.
    private func copyNote() {
        UIPasteboard.general.string = NoteWriter.shareable(model.note)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    /// Where the note is filed, what shape it is, and what it is tagged.
    ///
    /// Scrolls sideways rather than wrapping. A note with several tags would otherwise
    /// push the tabs and the text down the screen every time one was added.
    private var filingRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button("No folder") { model.move(to: nil) }
                    if !model.folders.isEmpty { Divider() }
                    ForEach(model.folders, id: \.self) { name in
                        Button(name) { model.move(to: name) }
                    }
                } label: {
                    chip(model.note.folder ?? "No folder", symbol: "folder")
                }

                Menu {
                    ForEach(model.templates) { template in
                        Button(template.name) { model.apply(template) }
                    }
                } label: {
                    chip(model.note.style ?? "Style", symbol: "text.alignleft")
                }

                // A menu, not a button. The whole chip used to be the remove control, so
                // tapping a tag to look at it deleted it, with nothing to undo. Removing is
                // now a deliberate second tap on a red item.
                ForEach(model.note.tags, id: \.self) { tag in
                    Menu {
                        Button("Remove #\(tag)", systemImage: "minus.circle", role: .destructive) {
                            model.removeTag(tag)
                        }
                    } label: {
                        Text("#\(tag)")
                            .font(.footnote)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color(.secondarySystemBackground)))
                    }
                    .accessibilityLabel("Tag \(tag)")
                    .accessibilityHint("Opens a menu to remove it")
                }

                TextField("Add tag", text: $newTag)
                    .textFieldStyle(.plain)
                    .font(.footnote)
                    .focused($taggingFocused)
                    .submitLabel(.done)
                    .frame(minWidth: 70)
                    .onSubmit {
                        model.addTags(newTag)
                        newTag = ""
                        // Kept focused, because tags arrive in twos and threes.
                        taggingFocused = true
                    }
            }
            .padding(.vertical, 2)
            // Every chip here is a menu, and a menu's label takes the tint. The row is
            // filing information, not a set of blue calls to action.
            .tint(.primary)
        }
    }

    private func chip(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.footnote)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color(.secondarySystemBackground)))
    }

    private func banner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            Text(text).font(.caption)
            Spacer()
            Button { model.problem = nil } label: { Image(systemName: "xmark").font(.caption2) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .thoughts:
            MarkdownEditor(
                text: $model.note.thoughts, isEditing: $writing, block: $block,
                inLink: $inLink, handle: editor)
                .overlay(alignment: .topLeading) {
                    if model.note.thoughts.isEmpty {
                        Text("Type what matters. Headings and lists are above the keyboard.")
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                }
        case .transcript:
            if model.note.transcript.isEmpty {
                Text("Start recording and what this iPhone hears will be transcribed here.")
                    .foregroundStyle(.tertiary)
                    .padding(.top, 12)
            } else {
                ScrollView {
                    Text(model.note.transcript)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.top, 12)
                }
            }
        case .summary:
            summaryTab
        }
    }

    @ViewBuilder private var summaryTab: some View {
        if !model.hasCheckedSummariser {
            Text("Checking\u{2026}").foregroundStyle(.tertiary).padding(.top, 12)
        } else if let reason = model.summariserUnavailableReason {
            VStack(alignment: .leading, spacing: 8) {
                Text("Summaries are unavailable").font(.headline)
                Text(reason).font(.callout).foregroundStyle(.secondary)
            }
            .padding(.top, 12)
        } else if model.note.summary.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Turn this note into a finished piece: an overview, the key points, what was decided, and who is doing what.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button {
                    model.generateSummary()
                } label: {
                    // Not sparkles: that is every product's AI button, and says nothing about
                    // what this one makes.
                    Label(model.isSummarising ? "Writing\u{2026}" : "Summarise", systemImage: "list.bullet.clipboard")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canSummarise)
                Text("Runs on this iPhone. Nothing is uploaded.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.top, 12)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SummaryText(markdown: model.note.summary)
                    HStack {
                        Button("Rewrite") { model.generateSummary() }
                            .disabled(!model.canSummarise)
                        Button("Copy") { UIPasteboard.general.string = model.note.summary }
                    }
                    .buttonStyle(.bordered)
                    .font(.callout)
                }
                .padding(.top, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// The record button. Large, and obvious from across a table: a phone that quietly
    /// stopped recording halfway through a meeting is worse than one that never started.
    private var recordBar: some View {
        HStack(spacing: 12) {
            if model.isRecording {
                Button {
                    model.togglePause()
                } label: {
                    Image(systemName: model.phase == .paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 54, height: 54)
                        .background(Circle().fill(Color(.secondarySystemBackground)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.phase == .paused ? "Resume recording" : "Pause recording")
            }
            Button {
                model.toggleRecording()
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        if model.phase == .recording {
                            Circle()
                                .fill(Color.red.opacity(0.35))
                                .frame(width: 14, height: 14)
                                .scaleEffect(1 + CGFloat(min(model.level, 1)) * 1.2)
                                .animation(.easeOut(duration: 0.12), value: model.level)
                        }
                        if model.phase == .transcribing || model.phase == .summarising {
                            ProgressView().controlSize(.small)
                        } else {
                            Circle()
                                // Red at rest too, as on the Mac: a record control is red.
                                .fill(model.phase == .paused ? Color.orange : Color.red)
                                .frame(width: 14, height: 14)
                        }
                    }
                    Text(model.phase.label).font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Capsule().fill(Color(.secondarySystemBackground)))
                .overlay(Capsule().strokeBorder(model.isRecording ? Color.red : Color(.separator)))
            }
            .buttonStyle(.plain)
            .disabled(!model.phase.acceptsPress)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
