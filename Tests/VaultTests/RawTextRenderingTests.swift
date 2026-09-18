import Foundation
import MurmurCore
import Testing
@testable import Vault

struct RawTextRenderingTests {
    private func take(text: String, rawText: String?) -> DictationTake {
        DictationTake(
            startedAt: Date(timeIntervalSince1970: 0),
            text: text,
            rawText: rawText,
            appName: "TextEdit",
            appBundleID: "com.apple.TextEdit",
            confidence: 0.9,
            wasInserted: true
        )
    }

    @Test func itRendersOnlyTheRefinedTextWhenNothingChanged() {
        let entry = DictationLogFormatter.entry(for: take(text: "Ship Murmur.", rawText: nil))
        #expect(entry.contains("Ship Murmur."))
        #expect(!entry.contains("heard:"))
    }

    /// Seeing what the model actually heard is the point of keeping the raw text.
    @Test func itRendersWhatWasHeardWhenRefinementChangedTheText() {
        let entry = DictationLogFormatter.entry(
            for: take(text: "Ship Murmur.", rawText: "um ship murmur."))
        #expect(entry.contains("Ship Murmur."))
        #expect(entry.contains("um ship murmur."))
        #expect(entry.contains("heard:"))
    }

    /// Measured, not assumed: the blockquote marker is only prepended to the interpolated
    /// string once, so it prefixes the first line of a multi-line rawText and nothing else.
    /// A second line lands as a bare line with no `>` of its own. This is not a claim that
    /// the rendering is right, only a pin on what it actually does today.
    @Test func multiLineRawTextOnlyPrefixesTheFirstLineWithTheBlockquoteMarker() {
        let entry = DictationLogFormatter.entry(
            for: take(text: "Ship Murmur.", rawText: "line one\nline two"))
        #expect(entry.contains("> heard: line one"))
        #expect(entry.contains("\nline two"))
        #expect(!entry.contains("> line two"))
    }
}

/// The note file is the only storage, so everything shown in the app has to survive a
/// round trip through it.
struct NoteRoundTripTests {
    private func note() -> Note {
        Note(
            title: "Isaac x Trevor",
            startedAt: Date(timeIntervalSince1970: 0),
            thoughts: "warranty pages\n- vendor + ours",
            transcript: "Trevor: structure by job type.",
            summary: "### Overview\nPlanned the warranty pages.\n\n### Decisions\n- By job type"
        )
    }

    @Test func everySectionSurvivesBeingWrittenAndReadBack() throws {
        let original = note()
        let parsed = try #require(NoteWriter.parse(NoteWriter.markdown(for: original)))
        #expect(parsed.title == original.title)
        #expect(parsed.thoughts == original.thoughts)
        #expect(parsed.transcript == original.transcript)
        #expect(parsed.summary == original.summary)
    }

    /// The summary carries its own headings. They are level three precisely so the note's
    /// own level two sections stay the outline, and a level three here would otherwise be
    /// read as starting a new section and swallow the rest of the file.
    @Test func theSummarysOwnHeadingsDoNotSplitTheNote() throws {
        let parsed = try #require(NoteWriter.parse(NoteWriter.markdown(for: note())))
        #expect(parsed.summary.contains("### Decisions"))
        #expect(parsed.transcript == "Trevor: structure by job type.")
    }

    @Test func aNoteWithNoSummaryRendersNoSummarySection() {
        var plain = note()
        plain.summary = ""
        #expect(!NoteWriter.markdown(for: plain).contains("## Summary"))
    }
}

/// A template body is full of level two headings, and they live inside the thoughts. The
/// parser has to tell the note's own structure apart from the user's writing, or every
/// note started from a template loses everything after its first heading on the next save.
struct TemplateHeadingTests {
    private func templated() -> Note {
        Note(
            title: "Acme discovery call",
            startedAt: Date(timeIntervalSince1970: 0),
            thoughts: """
                Attendees: Trevor, Sara

                ## Who they are
                - agency

                ## What is in the way
                - no warranty pages

                ## Next step
                - send the PDFs
                """,
            transcript: "Trevor: by Friday.",
            summary: "### Overview\nThey need warranty pages."
        )
    }

    @Test func aTemplatedNoteKeepsEveryHeadingThroughASaveAndReopen() throws {
        let parsed = try #require(NoteWriter.parse(NoteWriter.markdown(for: templated())))
        #expect(parsed.thoughts == templated().thoughts)
        #expect(parsed.thoughts.contains("## Next step"))
        #expect(parsed.thoughts.contains("send the PDFs"))
    }

    @Test func theNotesOwnSectionsStillSeparateCorrectly() throws {
        let parsed = try #require(NoteWriter.parse(NoteWriter.markdown(for: templated())))
        #expect(parsed.transcript == "Trevor: by Friday.")
        #expect(parsed.summary.contains("### Overview"))
        #expect(!parsed.thoughts.contains("Trevor: by Friday."))
    }
}
