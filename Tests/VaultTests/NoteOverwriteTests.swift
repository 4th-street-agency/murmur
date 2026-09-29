import Foundation
import MurmurCore
import Testing
@testable import Vault

private func inAVault(_ body: (NoteWriter) async throws -> Void) async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("murmur-overwrite-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try await body(NoteWriter(root: root))
}

@Test func twoNewNotesInTheSameMinuteDoNotOverwriteEachOther() async throws {
    // The filename is the title and a timestamp stamped to the minute, and the default
    // title is "Untitled note". Two notes started in the same minute computed the same
    // path, and the second was written straight over the first.
    try await inAVault { writer in
        var first = Note()
        first.title = "Untitled note"
        first.thoughts = "the first one, which must survive"
        let startedAt = first.startedAt
        _ = try await writer.save(first)

        var second = Note()
        second.title = "Untitled note"
        second.startedAt = startedAt
        second.thoughts = "the second one"
        _ = try await writer.save(second)

        let notes = await writer.list()
        #expect(notes.count == 2)
        #expect(notes.contains { $0.thoughts.contains("the first one") })
        #expect(notes.contains { $0.thoughts.contains("the second one") })
    }
}

@Test func savingTheSameNoteAgainStillWritesToItsOwnFile() async throws {
    // The other half. Autosave saves the open note over and over, and every save making
    // another file would fill the vault with copies.
    try await inAVault { writer in
        var note = Note()
        note.title = "Kickoff"
        note.thoughts = "first pass"
        note.fileURL = try await writer.save(note)

        note.thoughts = "second pass"
        let again = try await writer.save(note)

        #expect(again == note.fileURL)
        let notes = await writer.list()
        #expect(notes.count == 1)
        #expect(notes.first?.thoughts.contains("second pass") == true)
    }
}

@Test func retitlingOntoANameAnotherNoteHasKeepsBoth() async throws {
    try await inAVault { writer in
        var taken = Note()
        taken.title = "Standup"
        taken.thoughts = "the one that was already called that"
        _ = try await writer.save(taken)

        var renamed = Note()
        renamed.title = "Something else"
        renamed.startedAt = taken.startedAt
        renamed.thoughts = "the one being renamed"
        renamed.fileURL = try await writer.save(renamed)

        renamed.title = "Standup"
        _ = try await writer.save(renamed)

        let notes = await writer.list()
        #expect(notes.count == 2)
        #expect(notes.contains { $0.thoughts.contains("already called that") })
        #expect(notes.contains { $0.thoughts.contains("being renamed") })
    }
}
