import Foundation
import Testing
@testable import MurmurCore

struct NoteTemplateTests {
    private let templates = NoteTemplate.defaults

    @Test func itPicksTheTemplateAMeetingTitleSuggests() {
        #expect(NoteTemplate.suggested(for: "Acme discovery call", from: templates)?.name
                == "Discovery call")
        #expect(NoteTemplate.suggested(for: "Q4 brainstorm", from: templates)?.name == "Brainstorm")
        #expect(NoteTemplate.suggested(for: "Isaac / Trevor 1:1", from: templates)?.name
                == "One on one")
    }

    @Test func itIgnoresCase() {
        #expect(NoteTemplate.suggested(for: "DISCOVERY CALL", from: templates)?.name
                == "Discovery call")
    }

    /// An unasked-for template is worse than a blank note: the user has to read it before
    /// deleting it.
    @Test func itSuggestsNothingWhenNothingFits() {
        #expect(NoteTemplate.suggested(for: "Lunch", from: templates) == nil)
        #expect(NoteTemplate.suggested(for: "", from: templates) == nil)
    }

    /// "Discovery call" and "call" could both match; the more specific hint has to win or
    /// every call becomes whichever template happens to be listed first.
    @Test func theMoreSpecificHintWins() {
        let generic = NoteTemplate(name: "Generic", titleHints: ["call"], body: "x")
        let specific = NoteTemplate(name: "Specific", titleHints: ["discovery call"], body: "y")
        #expect(NoteTemplate.suggested(for: "Acme discovery call", from: [generic, specific])?.name
                == "Specific")
        #expect(NoteTemplate.suggested(for: "Acme discovery call", from: [specific, generic])?.name
                == "Specific")
    }

    @Test func anEmptyHintNeverMatchesEverything() {
        let sloppy = NoteTemplate(name: "Sloppy", titleHints: [""], body: "x")
        #expect(NoteTemplate.suggested(for: "anything at all", from: [sloppy]) == nil)
    }

    @Test func everyShippedTemplateHasANameAndTheBlankOneIsEmpty() {
        #expect(templates.allSatisfy { !$0.name.isEmpty })
        #expect(templates.first { $0.name == "Blank" }?.body == "")
        #expect(templates.filter { $0.name != "Blank" }.allSatisfy { !$0.body.isEmpty })
    }
}
