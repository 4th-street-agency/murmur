import Foundation
import Testing
@testable import Vault

/// A temporary vault that cleans up after itself.
private func withVault(_ body: (NoteWriter, URL) async throws -> Void) async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("murmur-notes-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try await body(NoteWriter(root: root), root)
}

// MARK: - The file format

@Test func tagsSurviveTheRoundTrip() {
    let note = Note(title: "Kickoff", tags: ["client", "onsite"], thoughtsFirst: "who said what")
    let parsed = NoteWriter.parse(NoteWriter.markdown(for: note))
    #expect(parsed?.tags == ["client", "onsite"])
}

@Test func aNoteWithNoTagsWritesNoTagLine() {
    let markdown = NoteWriter.markdown(for: Note(title: "Kickoff"))
    #expect(!markdown.contains("tags:"))
    // The front matter still has to close, which is what a naive append would break.
    #expect(markdown.contains("date: "))
    #expect(NoteWriter.parse(markdown)?.title == "Kickoff")
}

@Test func theBodySurvivesTheTagLine() {
    // Tags are inserted into the front matter, so the risk is that they run into the
    // body and the note's own content is parsed as metadata, or lost.
    var note = Note(title: "Kickoff", tags: ["client"])
    note.thoughts = "First line\n\nSecond line"
    note.transcript = "Spoken words"
    note.summary = "### Overview\nIt happened."
    let parsed = NoteWriter.parse(NoteWriter.markdown(for: note))
    #expect(parsed?.thoughts == "First line\n\nSecond line")
    #expect(parsed?.transcript == "Spoken words")
    #expect(parsed?.summary == "### Overview\nIt happened.")
    #expect(parsed?.tags == ["client"])
}

@Test func tagsTolerateHashesAndSpacing() {
    #expect(NoteWriter.tags(from: "  #client ,onsite,  ") == ["client", "onsite"])
    #expect(NoteWriter.tags(from: "") == [])
    #expect(NoteWriter.tags(from: " , , ") == [])
}

// MARK: - Folders on disk

@Test func aNoteInAFolderIsWrittenIntoThatDirectory() async throws {
    try await withVault { writer, root in
        var note = Note(title: "Kickoff")
        note.folder = "Client work"
        let url = try await writer.save(note)
        #expect(url.deletingLastPathComponent().lastPathComponent == "Client work")
        #expect(FileManager.default.fileExists(atPath: url.path))
        _ = root
    }
}

@Test func listFindsNotesInsideFoldersAndStampsThemWithIt() async throws {
    try await withVault { writer, _ in
        try await writer.save(Note(title: "Loose note"))
        var filed = Note(title: "Filed note", startedAt: Date().addingTimeInterval(-3600))
        filed.folder = "Client work"
        try await writer.save(filed)

        let listed = await writer.list()
        #expect(listed.count == 2)
        #expect(listed.first { $0.title == "Loose note" }?.folder == nil)
        #expect(listed.first { $0.title == "Filed note" }?.folder == "Client work")
        // Newest first, which the folder walk must not disturb.
        #expect(listed.first?.title == "Loose note")
    }
}

@Test func folderNamesSeesADirectoryMadeByHand() async throws {
    try await withVault { writer, root in
        let made = try await writer.createFolder(named: "Client work")
        #expect(made == "Client work")
        // A folder the user made in Finder counts too: the directory is the folder.
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("notes/Personal", isDirectory: true),
            withIntermediateDirectories: true)
        let names = await writer.folderNames()
        #expect(names == ["Client work", "Personal"])
    }
}

@Test func aFolderNameKeepsItsSpacesButLosesItsSlashes() {
    #expect(NoteWriter.folderName("Client work") == "Client work")
    #expect(NoteWriter.folderName("Acme/Q4") == "Acme-Q4")
    #expect(NoteWriter.folderName("  ") == "Folder")
}

// MARK: - Moving and renaming

@Test func movingANoteLeavesNoCopyBehind() async throws {
    try await withVault { writer, _ in
        var note = Note(title: "Kickoff")
        note.fileURL = try await writer.save(note)

        note.folder = "Client work"
        note.fileURL = try await writer.save(note)

        let listed = await writer.list()
        // The failure this guards is the note appearing twice, once in each place.
        #expect(listed.count == 1)
        #expect(listed.first?.folder == "Client work")
    }
}

@Test func retitlingANoteLeavesNoCopyBehind() async throws {
    try await withVault { writer, _ in
        var note = Note(title: "Kickoff")
        note.fileURL = try await writer.save(note)

        note.title = "Kickoff with Acme"
        note.fileURL = try await writer.save(note)

        let listed = await writer.list()
        #expect(listed.count == 1)
        #expect(listed.first?.title == "Kickoff with Acme")
    }
}

@Test func aNoteWithNoRecordedFileIsNotDeletedFromUnderItself() async throws {
    // fileURL is nil for a note that has never been saved. Save must not interpret that
    // as "delete something" and must not delete the file it just wrote.
    try await withVault { writer, _ in
        let url = try await writer.save(Note(title: "Kickoff"))
        #expect(FileManager.default.fileExists(atPath: url.path))
    }
}

// MARK: - hasContent

@Test func anUntouchedNoteHasNothingWorthSaving() {
    #expect(!Note().hasContent)
    #expect(!Note(title: "   ").hasContent)
    #expect(Note(title: "Kickoff").hasContent)
    #expect(Note(thoughts: "a thought").hasContent)
}

private extension Note {
    /// Convenience for the tests that only need one body field set.
    init(title: String, tags: [String], thoughtsFirst: String) {
        self.init(title: title, thoughts: thoughtsFirst, tags: tags)
    }
}

// MARK: - Style

@Test func styleSurvivesTheRoundTrip() {
    var note = Note(title: "Kickoff", tags: ["client"])
    note.style = "Discovery call"
    note.thoughts = "Body text"
    let parsed = NoteWriter.parse(NoteWriter.markdown(for: note))
    #expect(parsed?.style == "Discovery call")
    // The style line sits in the front matter beside the tags, so the risk is the two
    // running together or the body being swallowed.
    #expect(parsed?.tags == ["client"])
    #expect(parsed?.thoughts == "Body text")
}

@Test func aNoteWithNoStyleWritesNoStyleLine() {
    let markdown = NoteWriter.markdown(for: Note(title: "Kickoff"))
    #expect(!markdown.contains("style:"))
    #expect(NoteWriter.parse(markdown)?.style == nil)
}

@Test func aStyleWithoutTagsStillLandsInTheFrontMatter() {
    var note = Note(title: "Kickoff")
    note.style = "Brainstorm"
    #expect(NoteWriter.parse(NoteWriter.markdown(for: note))?.style == "Brainstorm")
}

// MARK: - Deleting

@Test func aDeletedNoteLeavesTheListButNotTheDisk() async throws {
    try await withVault { writer, root in
        var note = Note(title: "Kickoff")
        note.fileURL = try await writer.save(note)
        try await writer.save(Note(title: "Keep me", startedAt: Date().addingTimeInterval(-60)))

        try await writer.delete(note)

        let listed = await writer.list()
        #expect(listed.map(\.title) == ["Keep me"])
        // Recoverable: the point of a trash folder is that it is not a deletion.
        let trashed = try FileManager.default.contentsOfDirectory(
            atPath: root.appendingPathComponent("notes/.trash").path)
        #expect(trashed.count == 1)
    }
}

@Test func theTrashIsNotAFolderTheAppShows() async throws {
    try await withVault { writer, _ in
        var note = Note(title: "Kickoff")
        note.fileURL = try await writer.save(note)
        try await writer.delete(note)
        // A dot-prefixed directory must not turn up beside the user's own folders.
        #expect(await writer.folderNames() == [])
    }
}

@Test func deletingTwoNotesOfTheSameNameKeepsBoth() async throws {
    // Filenames are stamped to the minute, so two notes made in one minute collide. The
    // second deletion must not overwrite the first in the trash.
    try await withVault { writer, root in
        let stamp = Date()
        var first = Note(title: "Kickoff", startedAt: stamp)
        first.fileURL = try await writer.save(first)
        try await writer.delete(first)

        var second = Note(title: "Kickoff", startedAt: stamp)
        second.thoughts = "different note, same name"
        second.fileURL = try await writer.save(second)
        try await writer.delete(second)

        let trashed = try FileManager.default.contentsOfDirectory(
            atPath: root.appendingPathComponent("notes/.trash").path)
        #expect(trashed.count == 2)
    }
}

@Test func deletingANoteThatWasNeverSavedIsHarmless() async throws {
    try await withVault { writer, _ in
        let where_ = try await writer.delete(Note(title: "Never saved"))
        #expect(where_ == nil)
    }
}

@Test func aNoteInAFolderCanBeDeletedToo() async throws {
    try await withVault { writer, _ in
        var note = Note(title: "Kickoff")
        note.folder = "Client work"
        note.fileURL = try await writer.save(note)
        try await writer.delete(note)
        #expect(await writer.list().isEmpty)
    }
}

@Test func twoNotesInTheSameMinuteHaveDifferentIdentities() {
    // Selecting rows needs an id that actually distinguishes them.
    let stamp = Date()
    var a = Note(title: "One", startedAt: stamp)
    var b = Note(title: "Two", startedAt: stamp)
    a.fileURL = URL(fileURLWithPath: "/vault/notes/a.md")
    b.fileURL = URL(fileURLWithPath: "/vault/notes/b.md")
    #expect(a.id != b.id)
}
