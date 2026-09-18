import Foundation
import Testing
@testable import Intelligence

struct SummarizerTests {
    private let budget = 200

    private func sentences(_ count: Int) -> String {
        (1...count).map { "This is sentence number \($0) in the transcript." }
            .joined(separator: " ")
    }

    @Test func shortTextIsOneChunk() {
        let text = "A short meeting."
        #expect(FoundationModelsSummarizer.chunk(text, budget: budget) == [text])
    }

    @Test func longTextIsSplitIntoSeveralChunks() {
        let chunks = FoundationModelsSummarizer.chunk(sentences(40), budget: budget)
        #expect(chunks.count > 1)
    }

    /// A chunk over budget defeats the point: the model silently drops the overflow, and on
    /// a meeting that means losing the end, where decisions live.
    @Test func everyChunkRespectsTheBudget() {
        for source in [sentences(40), sentences(200)] {
            for chunk in FoundationModelsSummarizer.chunk(source, budget: budget) {
                #expect(chunk.count <= budget, "chunk of \(chunk.count) exceeded \(budget)")
            }
        }
    }

    /// Cutting mid-sentence hands the model half a statement, which is how a summary ends
    /// up asserting the opposite of what was said.
    @Test func chunksDoNotEndMidSentence() {
        for chunk in FoundationModelsSummarizer.chunk(sentences(40), budget: budget) {
            let trimmed = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(trimmed.hasSuffix(".") || trimmed.hasSuffix("?") || trimmed.hasSuffix("!"),
                    "chunk ended mid-sentence: ...\(trimmed.suffix(40))")
        }
    }

    /// Nothing may be dropped on the floor by the splitter.
    @Test func chunkingLosesNoContent() {
        let source = sentences(60)
        let rejoined = FoundationModelsSummarizer.chunk(source, budget: budget)
            .joined(separator: " ")
            .replacingOccurrences(of: "\n", with: " ")
        let squash = { (text: String) in
            text.components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }.joined(separator: " ")
        }
        #expect(squash(rejoined) == squash(source))
    }

    @Test func aParagraphLongerThanTheBudgetStillSplits() {
        let wall = sentences(100)
        let chunks = FoundationModelsSummarizer.chunk(wall, budget: budget)
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.count <= budget })
    }

    /// A single sentence past the budget is pathological. It must come back whole rather
    /// than sliced through a word.
    @Test func oneEnormousSentenceIsNotCutInHalf() {
        let giant = String(repeating: "word ", count: 200) + "end."
        let chunks = FoundationModelsSummarizer.chunk(giant, budget: budget)
        #expect(chunks.count == 1)
        #expect(chunks[0] == giant)
    }

    @Test func emptyTextSurvives() {
        #expect(FoundationModelsSummarizer.chunk("", budget: budget) == [""])
    }

    // MARK: - Source ordering

    /// What the user typed leads, because they wrote it deliberately and the transcript is
    /// whatever happened to be said.
    @Test func typedNotesComeBeforeTheTranscript() {
        let source = FoundationModelsSummarizer.source(
            thoughts: "ship the warranty pages", transcript: "we talked about warranties")
        let typedAt = source.range(of: "ship the warranty pages")!.lowerBound
        let heardAt = source.range(of: "we talked about warranties")!.lowerBound
        #expect(typedAt < heardAt)
    }

    @Test func eitherSideAloneIsEnough() {
        #expect(FoundationModelsSummarizer.source(thoughts: "just typed", transcript: "")
            .contains("just typed"))
        #expect(FoundationModelsSummarizer.source(thoughts: "", transcript: "just heard")
            .contains("just heard"))
    }

    @Test func nothingAtAllProducesNothing() {
        #expect(FoundationModelsSummarizer.source(thoughts: "  ", transcript: "\n").isEmpty)
    }
}
