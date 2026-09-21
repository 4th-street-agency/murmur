import MurmurCore
import SwiftUI

/// Edit the starting shapes a note can take.
///
/// A list beside an editor rather than a modal, because templates are written by comparing
/// them: the reason to open one is usually that another already says what you want.
struct TemplatesPane: View {
    @ObservedObject var settings: AppSettings
    @State private var selectedID: UUID?
    /// The template being edited, held locally.
    ///
    /// Typing writes here and a save follows shortly after, rather than writing a file per
    /// keystroke: each template is its own file in the vault now, and the vault is
    /// somewhere the user's sync provider is watching.
    @State private var draft: NoteTemplate?
    @State private var saving: Task<Void, Never>?

    private var templates: [NoteTemplate] { settings.templates }

    var body: some View {
        PaneCanvas {
            PaneHeader(title: "Templates") {
                Button("Add new") { add() }.buttonStyle(PrimaryPill())
            }
            Text("A template fills a new note with the questions worth answering. Pick one when you start a note, or let a meeting's title choose it.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .top, spacing: 18) {
                list.frame(width: 220)
                editor.frame(maxWidth: .infinity, alignment: .topLeading)
            }

            HStack {
                Spacer()
                Button("Restore the shipped templates") {
                    for template in NoteTemplate.defaults { settings.saveTemplate(template) }
                    selectedID = NoteTemplate.defaults.first?.id
                }
                .buttonStyle(.link).font(.caption)
            }
        }
        .onAppear {
            settings.loadTemplates()
            if selectedID == nil { selectedID = templates.first?.id }
        }
        .onChange(of: selectedID) { _, _ in
            // Whatever was being typed is written before moving on, or switching rows
            // would quietly discard it.
            flush()
            draft = templates.first { $0.id == selectedID }
        }
        .onChange(of: settings.templates) { _, new in
            if draft == nil { draft = new.first { $0.id == selectedID } }
        }
    }

    private var list: some View {
        BorderedList {
            ForEach(Array(templates.enumerated()), id: \.element.id) { index, template in
                VStack(spacing: 0) {
                    Button {
                        selectedID = template.id
                    } label: {
                        HStack(spacing: 8) {
                            Text(template.name.isEmpty ? "Untitled" : template.name)
                                .font(.system(size: 13,
                                              weight: template.id == selectedID ? .semibold : .regular))
                                .lineLimit(1)
                            Spacer()
                            if !template.titleHints.isEmpty {
                                Image(systemName: "wand.and.stars")
                                    .font(.system(size: 10)).foregroundStyle(.tertiary)
                                    .help("Suggested automatically from a meeting title")
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .contentShape(Rectangle())
                        .background(template.id == selectedID ? Theme.inset : Color.clear)
                    }
                    .buttonStyle(.plain)

                    if index < templates.count - 1 {
                        Rectangle().fill(Theme.hairline).frame(height: 1)
                    }
                }
            }
        }
    }

    @ViewBuilder private var editor: some View {
        if draft != nil, let current = draft {
            let binding = Binding<NoteTemplate>(
                get: { draft ?? current },
                set: { draft = $0; scheduleSave() })
            VStack(alignment: .leading, spacing: 14) {
                TextField("Name", text: binding.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18, weight: .semibold))

                VStack(alignment: .leading, spacing: 5) {
                    Text("Suggest for meetings whose title contains")
                        .font(.system(size: 12, weight: .medium))
                    TextField("discovery, intro call", text: Binding(
                        get: { binding.wrappedValue.titleHints.joined(separator: ", ") },
                        set: { text in
                            binding.wrappedValue.titleHints = text
                                .components(separatedBy: ",")
                                .map { $0.trimmingCharacters(in: .whitespaces) }
                                .filter { !$0.isEmpty }
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    Text("Separate with commas. Leave empty to never suggest it. The longest match wins, so \"discovery call\" beats \"call\".")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Body").font(.system(size: 12, weight: .medium))
                    TextEditor(text: binding.body)
                        .font(.system(size: 13, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 260)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: Theme.rowRadius).fill(Theme.inset))
                    Text("Markdown. This is what a new note starts with.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                HStack {
                    Button("Duplicate") { duplicate(current) }
                    Button("Delete", role: .destructive) { delete(current) }
                        // Something has to remain selectable, or "New note" offers nothing.
                        .disabled(templates.count <= 1)
                    Spacer()
                }
            }
        } else {
            Text("Select a template to edit it.")
                .font(.callout).foregroundStyle(.tertiary)
        }
    }

    /// Writes the draft after a pause, and once more when leaving it.
    private func scheduleSave() {
        saving?.cancel()
        guard let draft else { return }
        saving = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            settings.saveTemplate(draft)
        }
    }

    private func flush() {
        saving?.cancel()
        if let draft { settings.saveTemplate(draft) }
    }

    private func add() {
        let new = NoteTemplate(name: "New template", body: "## \n- \n")
        settings.saveTemplate(new)
        draft = new
        selectedID = new.id
    }

    private func duplicate(_ template: NoteTemplate) {
        var copy = template
        copy.id = UUID()
        copy.name = "\(template.name) copy"
        // Hints are dropped: two templates claiming the same title would make the
        // suggestion depend on list order, which is not something a user can see.
        copy.titleHints = []
        settings.saveTemplate(copy)
        draft = copy
        selectedID = copy.id
    }

    private func delete(_ template: NoteTemplate) {
        saving?.cancel()
        draft = nil
        settings.deleteTemplate(template)
        selectedID = templates.first { $0.id != template.id }?.id
    }
}
