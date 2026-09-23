import Foundation
import MurmurCore
import Testing
@testable import Vault

/// A note as the list holds one: read from the vault, so it has a file behind it.
///
/// The file matters. `Note.id` falls back to the start time for a note that has never
/// been saved, and two built in the same instant then share an identity, which made the
/// first version of these tests pass or fail depending on how busy the machine was.
private func note(_ title: String) -> Note {
    var note = Note()
    note.title = title
    note.fileURL = URL(fileURLWithPath: "/tmp/murmur-test/\(title).md")
    return note
}

@Test func nothingRecordingMeansNothingIsProtected() {
    let notes = [note("one"), note("two")]
    #expect(NoteDeletion.allowed(notes, recording: nil).count == 2)
    #expect(NoteDeletion.refused(notes, recording: nil).isEmpty)
}

@Test func theRecordingNoteIsHeldBack() {
    let live = note("in progress")
    let other = note("finished")
    let allowed = NoteDeletion.allowed([live, other], recording: live)
    #expect(allowed.map(\.id) == [other.id])
}

@Test func theRecordingNoteIsReportedAsRefusedSoItCanBeExplained() {
    let live = note("in progress")
    let refused = NoteDeletion.refused([live, note("finished")], recording: live)
    #expect(refused.map(\.id) == [live.id])
}

@Test func recordingSomethingNotInTheListStopsNothing() {
    let elsewhere = note("a different note")
    let notes = [note("one"), note("two")]
    #expect(NoteDeletion.allowed(notes, recording: elsewhere).count == 2)
    #expect(NoteDeletion.refused(notes, recording: elsewhere).isEmpty)
}

@Test func everyNoteIsEitherAllowedOrRefusedAndNeverBoth() {
    let live = note("in progress")
    let notes = [live, note("a"), note("b")]
    let allowed = Set(NoteDeletion.allowed(notes, recording: live).map(\.id))
    let refused = Set(NoteDeletion.refused(notes, recording: live).map(\.id))
    #expect(allowed.isDisjoint(with: refused))
    #expect(allowed.union(refused) == Set(notes.map(\.id)))
}
