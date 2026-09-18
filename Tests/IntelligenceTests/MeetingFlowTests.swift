import CalendarKit
import Foundation
import MurmurCore
import Testing
import Vault
@testable import Intelligence

/// The whole path a meeting takes: calendar entry, template, note, transcript, summary,
/// file on disk, and back again.
///
/// The pieces are each tested on their own. This is the one that would catch them not
/// composing, which is where a feature made of correct parts usually fails.
struct MeetingFlowTests {
    private func meeting() -> Meeting {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        return Meeting(
            id: "flow-1",
            title: "Acme discovery call",
            startsAt: start,
            endsAt: start.addingTimeInterval(1800),
            attendees: ["Trevor Leisek", "Sara Chen"]
        )
    }

    /// What the notetaker does when you press "Take notes" on a meeting.
    private func note(for meeting: Meeting, templates: [NoteTemplate]) -> Note {
        let template = NoteTemplate.suggested(for: meeting.title, from: templates)
        var note = Note(title: meeting.title, startedAt: Date())
        var opening = ""
        if !meeting.attendees.isEmpty {
            opening = "Attendees: " + meeting.attendees.joined(separator: ", ") + "\n\n"
        }
        note.thoughts = opening + (template?.body ?? "")
        return note
    }

    @Test func aMeetingBecomesATitledNoteWithItsPeopleAndTheRightTemplate() {
        let note = note(for: meeting(), templates: NoteTemplate.defaults)
        #expect(note.title == "Acme discovery call")
        #expect(note.thoughts.contains("Trevor Leisek"))
        #expect(note.thoughts.contains("Sara Chen"))
        // "discovery" in the title should have selected the discovery template.
        #expect(note.thoughts.contains("What they are trying to do"))
    }

    @Test func theNoteSurvivesTheRoundTripToDiskAndBack() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("murmur-flow-\(UUID().uuidString)")
        let writer = NoteWriter(root: directory)
        var original = note(for: meeting(), templates: NoteTemplate.defaults)
        original.transcript = "Trevor: we need the warranty pages by Friday."
        original.summary = "### Overview\nThey need warranty pages."

        let url = writer.url(for: original)
        try Data(NoteWriter.markdown(for: original).utf8).write(
            to: url, options: .atomic, createDirectoryAt: url.deletingLastPathComponent())

        let reopened = try #require(NoteWriter.parse(String(contentsOf: url, encoding: .utf8)))
        #expect(reopened.title == original.title)
        #expect(reopened.thoughts == original.thoughts)
        #expect(reopened.transcript == original.transcript)
        #expect(reopened.summary == original.summary)
    }

    /// The end of the flow: a real transcript through the real on-device model.
    ///
    /// Asserts only what must be true of any faithful summary, since the wording is the
    /// model's to choose: it has to mention the thing that was decided and name the person
    /// who took it on, and it must not have invented the sum of money that was never said.
    @Test(.enabled(if: FoundationModelsSummarizer().isAvailable))
    func aRecordedMeetingSummarisesIntoADeliverable() async throws {
        let summarizer = FoundationModelsSummarizer()
        let summary = try await summarizer.summarise(
            title: "Acme discovery call",
            thoughts: "Attendees: Trevor Leisek, Sara Chen",
            transcript: """
                Sara: the main gap is our warranty pages. Customers call us to ask what is covered.
                Trevor: I can compile the vendor PDFs for the top five models by Friday.
                Sara: good. And we should structure them by job type, not a search box.
                Trevor: agreed, I will take that on.
                """
        )
        #expect(!summary.isEmpty)
        #expect(summary.lowercased().contains("warranty"))
        #expect(summary.contains("Trevor"))
        // Nothing in the transcript named a price, so a figure here would be invention.
        #expect(!summary.contains("$"))
    }
}

private extension Data {
    func write(to url: URL, options: Data.WritingOptions, createDirectoryAt directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(to: url, options: options)
    }
}
