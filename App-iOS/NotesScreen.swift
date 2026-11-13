import MurmurCore
import SwiftUI
import Vault

/// The list. Opened in a hurry, so one large button and everything else out of the way.
struct NotesScreen: View {
    @ObservedObject var vault: VaultLocation
    @ObservedObject var model: PhoneNotesModel

    @State private var query = ""
    @State private var folder: String?
    @State private var showingNote = false
    @State private var showingSettings = false
    @State private var selection = Set<Note.ID>()
    @State private var editMode: EditMode = .inactive
    @State private var confirmingDelete = false
    @State private var namingFolder = false
    @State private var newFolderName = ""

    var body: some View {
        NavigationStack {
            List(selection: $selection) {
                if !editMode.isEditing {
                    Section {
                        folderPicker
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    }
                }
                Section {
                    if visible.isEmpty {
                        Text(emptyMessage)
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    } else {
                        ForEach(visible) { note in
                            NoteRow(note: note, showsFolder: folder == nil)
                                // Not a Button, and the gesture is attached only when it
                                // has something to do. A Button swallows the tap List
                                // uses to tick a row, and so does an `onTapGesture` that
                                // is present but returns early: the row still consumes
                                // the tap, so nothing gets selected.
                                .modifier(TapToOpen(enabled: !editMode.isEditing) {
                                    model.open(note)
                                    showingNote = true
                                })
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        model.delete([note])
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Notes")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSettings = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .disabled(editMode.isEditing)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !model.notes.isEmpty { EditButton() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    if model.isPreparingModel { modelBanner }
                    if editMode.isEditing {
                        deleteButton
                    } else {
                        SearchField(query: $query)
                        newNoteButton
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                // A solid background rather than `.bar`. The material renders its content
                // vibrantly, which blended the button's `Color.primary` fill into a mid
                // grey instead of the black the Mac uses.
                .background {
                    Color(.systemBackground)
                        .overlay(alignment: .top) {
                            Divider().opacity(0.5)
                        }
                        .ignoresSafeArea()
                }
            }
            // Driven by a flag rather than by the note itself: which note is open is
            // already the model's business, and routing on the value would mean making
            // `Note` hashable to satisfy navigation rather than because it is a key.
            .navigationDestination(isPresented: $showingNote) {
                NoteScreen(model: model)
            }
            .sheet(isPresented: $showingSettings) {
                SettingsScreen(vault: vault)
            }
            .environment(\.editMode, $editMode)
            // Leaving edit mode with rows still ticked would delete them on the next
            // visit, having forgotten they were chosen.
            .onChange(of: editMode.isEditing) { _, editing in
                if !editing { selection.removeAll() }
            }
            .confirmationDialog(
                selection.count == 1
                    ? "Delete this note?"
                    : "Delete \(selection.count) notes?",
                isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    model.delete(model.notes.filter { selection.contains($0.id) })
                    selection.removeAll()
                    editMode = .inactive
                }
            } message: {
                Text("They move to a trash folder in your vault, so you can get them back "
                    + "from the Files app.")
            }
            .alert("New folder", isPresented: $namingFolder) {
                TextField("Client work", text: $newFolderName)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    let wanted = newFolderName
                    Task {
                        // Opened straight away: making a folder is something you do in
                        // order to put a note in it.
                        if let made = await model.createFolder(named: wanted) { folder = made }
                    }
                }
            } message: {
                Text("Folders are real directories in your vault, so they show up on your Mac too.")
            }
            .refreshable { model.refresh() }
            .onAppear { model.refresh() }
        }
    }

    /// Pinned to the bottom and full width, rather than a pencil in the top corner.
    ///
    /// Starting a note is the only thing this screen is for, and the top right corner of a
    /// phone this size is the hardest place on it to reach one-handed.
    private var newNoteButton: some View {
        // A menu rather than a button, as on the Mac: the shape of a note is worth
        // choosing before the meeting starts, not while someone is talking.
        Menu {
            Button("Blank") { start(.blank) }
            Divider()
            ForEach(model.templates.filter {
                $0.name.caseInsensitiveCompare(NoteTemplate.blank.name) != .orderedSame
            }) { template in
                Button(template.name) { start(template) }
            }
        } label: {
            Label("New note", systemImage: "square.and.pencil")
                .font(.body.weight(.semibold))
                // The Mac's primary button is `Color.primary` on the window background,
                // so the phone uses the same pair rather than the system accent.
                .foregroundStyle(Color(.systemBackground))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    // Continuous, and sized to sit inside the screen's own corner rather
                    // than fight it: a capsule this wide reads as a separate object
                    // floating in the bar, a nested radius reads as part of the phone.
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(Color.primary))
        }
        .menuStyle(.borderlessButton)
    }

    /// A note started inside a folder is filed there and picks up that folder's tags.
    private func start(_ template: NoteTemplate) {
        model.newNote(template: template, folder: folder, tags: [])
        showingNote = true
    }

    /// Takes the New note button's place while choosing, so the destructive action sits
    /// where the hand already is rather than in the far corner.
    private var deleteButton: some View {
        Button(role: .destructive) {
            confirmingDelete = true
        } label: {
            Label(
                selection.isEmpty ? "Select notes" : "Delete \(selection.count)",
                systemImage: "trash")
                .font(.body.weight(.semibold))
                .foregroundStyle(selection.isEmpty ? Color.secondary : Color(.systemBackground))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(selection.isEmpty ? Color(.secondarySystemBackground) : Color.red))
        }
        .buttonStyle(.plain)
        .disabled(selection.isEmpty)
    }

    /// Said out loud, because the first launch fetches a 451MB model and a quiet wait
    /// looks exactly like a broken app.
    private var modelBanner: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Getting the speech model ready. This happens once.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    private var folderPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                FolderChip(name: "All", selected: folder == nil) { folder = nil }
                ForEach(model.folders, id: \.self) { name in
                    FolderChip(name: name, selected: folder == name) { folder = name }
                }
                Button {
                    newFolderName = ""
                    namingFolder = true
                } label: {
                    Label("New", systemImage: "folder.badge.plus")
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().strokeBorder(
                            Color(.separator), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var emptyMessage: String {
        if !query.trimmingCharacters(in: .whitespaces).isEmpty { return "Nothing matches that." }
        if folder != nil { return "This folder is empty." }
        return "No notes yet. Tap New note to start one."
    }

    private var visible: [Note] {
        let base = folder.map { name in model.notes.filter { $0.folder == name } } ?? model.notes
        return NoteSearch.filter(base, query: query)
    }
}

/// Opens a note on tap, and stays out of the way while rows are being selected.
private struct TapToOpen: ViewModifier {
    let enabled: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.contentShape(Rectangle()).onTapGesture(perform: action)
        } else {
            content
        }
    }
}

private struct SearchField: View {
    @Binding var query: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
            TextField("Search notes, or #tag", text: $query)
                .textFieldStyle(.plain)
                .focused($focused)
                .submitLabel(.search)
            if !query.isEmpty {
                Button {
                    query = ""
                    focused = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(Capsule().fill(Color(.secondarySystemBackground)))
    }
}

private struct FolderChip: View {
    let name: String
    let selected: Bool
    let tap: () -> Void

    var body: some View {
        Button(action: tap) {
            Text(name)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(selected ? Color.accentColor.opacity(0.18) : Color(.secondarySystemFill)))
                .foregroundStyle(selected ? Color.accentColor : .primary)
        }
        .buttonStyle(.plain)
    }
}

private struct NoteRow: View {
    let note: Note
    let showsFolder: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: note.transcript.isEmpty ? "doc.text" : "waveform")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemFill)))
            VStack(alignment: .leading, spacing: 3) {
                Text(note.displayTitle).font(.body.weight(.medium)).lineLimit(1)
                // One run of text rather than three views side by side. As separate views
                // at large text sizes, the date squeezed into a column two lines tall
                // beside the tags, with the separator stranded between them. One string
                // wraps like a sentence and truncates at its end.
                Text(meta)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }

    private var meta: String {
        var parts = [note.startedAt.formatted(.dateTime.month().day().hour().minute())]
        if showsFolder, let folder = note.folder { parts.append(folder) }
        if !note.tags.isEmpty { parts.append(note.tags.map { "#\($0)" }.joined(separator: " ")) }
        return parts.joined(separator: " \u{00B7} ")
    }
}
