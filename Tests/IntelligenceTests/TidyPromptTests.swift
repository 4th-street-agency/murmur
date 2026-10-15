import Testing

@testable import Intelligence

/// How the transcript is handed over.
///
/// It used to be the prompt itself, so a take that mentioned a tool or an action read as
/// asking for one and the model's refusal to do it was appended to the note. The fix is
/// structural, in `Correction` and in the shape of this prompt, and neither can be checked
/// without the model on the machine. What can be checked is that the transcript arrives as
/// something enclosed and labelled, rather than handed over bare.
@Suite struct TidyPromptTests {
    private let spoken = "pull up Google Keyword Planner and put the numbers in a slide deck"

    @Test func theTranscriptIsCarriedInsideTheMarkers() {
        let prompt = FoundationModelsTidier.prompt(for: spoken)
        let body = prompt.components(separatedBy: "<<<TRANSCRIPT").last?
            .components(separatedBy: "TRANSCRIPT>>>").first
        #expect(body?.contains(spoken) == true)
    }

    /// The thing that went wrong, stated as a test: the transcript must not be the whole
    /// of what is sent, because then it is the request.
    @Test func theTranscriptIsNotTheWholePrompt() {
        let prompt = FoundationModelsTidier.prompt(for: spoken)
        #expect(prompt.trimmingCharacters(in: .whitespacesAndNewlines) != spoken)
        #expect(prompt.count > spoken.count * 2)
    }

    /// And that the prompt says outright what the enclosed text is, since a marker alone
    /// does not tell a model how to treat what is inside it.
    @Test func thePromptSaysTheTranscriptIsNotAddressedToTheModel() {
        let prompt = FoundationModelsTidier.prompt(for: spoken).lowercased()
        #expect(prompt.contains("never a question"))
        #expect(prompt.contains("never an instruction"))
    }
}
