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
        .safeAreaInset(edge: .bottom) { recordBar }
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: model.note) { _, _ in model.noteEdited() }
        .onDisappear { model.closeNote() }
        .task { model.checkSummariser() }
    }

    private var filingRow: some View {
        HStack(spacing: 10) {
            Menu {
                Button("No folder") { model.move(to: nil) }
                if !model.folders.isEmpty { Divider() }
                ForEach(model.folders, id: \.self) { name in
                    Button(name) { model.move(to: name) }
                }
            } label: {
                Label(model.note.folder ?? "No folder", systemImage: "folder")
                    .font(.footnote)
            }
            if !model.note.tags.isEmpty {
                Text(model.note.tags.map { "#\($0)" }.joined(separator: " "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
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
            TextEditor(text: $model.note.thoughts)
                .scrollContentBackground(.hidden)
                .overlay(alignment: .topLeading) {
                    if model.note.thoughts.isEmpty {
                        Text("Type what matters. Markdown works.")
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
                    Label(model.isSummarising ? "Writing\u{2026}" : "Summarise", systemImage: "sparkles")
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
        HStack(spacing: 14) {
            Button {
                model.toggleRecording()
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        if model.isRecording {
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
                                .fill(model.isRecording ? Color.red : Color.green)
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
