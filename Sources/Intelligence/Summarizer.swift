import Foundation
import FoundationModels
import MurmurCore

/// Turns a note into a finished deliverable.
public protocol Summarizing: Sendable {
    var isAvailable: Bool { get }
    /// - Parameters:
    ///   - thoughts: what the user typed, which outranks the transcript when they disagree.
    ///   - transcript: what was said.
    func summarise(title: String, thoughts: String, transcript: String) async throws -> String
}

/// Summarises with Apple's on-device model.
///
/// Chosen over a hosted API because it needs no key, costs nothing, works on a plane, and
/// keeps a meeting transcript on the machine that recorded it. Measured on this Mac: a
/// short meeting summarised in 4.4 seconds, with owners attributed correctly and nothing
/// invented.
public struct FoundationModelsSummarizer: Summarizing {
    /// Roughly how much source text to hand the model at once.
    ///
    /// The context window is finite and an hour of speech is far past it, so anything
    /// longer is summarised in passes. Measured in characters rather than tokens because
    /// the exact tokeniser is not exposed and this only needs to be safely under.
    static let chunkBudget = 6_000

    public init() {}

    public var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// Why it cannot run, in words worth showing a user.
    public var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.deviceNotEligible):
            return "This \(Self.deviceWord) does not support Apple's on-device model."
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Turn on Apple Intelligence in \(Self.settingsWord) to summarise notes."
        case .unavailable(.modelNotReady):
            return "The on-device model is still downloading. Try again shortly."
        case .unavailable:
            return "Apple's on-device model is unavailable right now."
        @unknown default:
            return "Apple's on-device model is unavailable right now."
        }
    }

    #if os(iOS)
    private static let deviceWord = "iPhone"
    private static let settingsWord = "Settings"
    #else
    private static let deviceWord = "Mac"
    private static let settingsWord = "System Settings"
    #endif

    /// Runs a prompt, turning the framework's errors into something worth reading.
    ///
    /// `LanguageModelSession` throws errors whose `localizedDescription` is
    /// "The operation couldn't be completed. (FoundationModels.LanguageModelError error
    /// -1.)", which tells a user nothing and cannot be acted on. The most likely cause by
    /// far is that the model's assets are not on the device yet: `availability` reports
    /// `.available` before the weights have finished arriving, so the check above passes
    /// and generation still fails. Measured in the iOS simulator, where the catalog is
    /// empty: availability said available, and the request failed with error -1.
    private static func generate(_ session: LanguageModelSession, _ prompt: String) async throws -> String {
        do {
            return try await session.respond(to: prompt).content
        } catch {
            throw MurmurError.transcriptionFailed(
                reason: "Apple's on-device model could not be reached. It may still be "
                    + "downloading, or Apple Intelligence may be off in \(Self.settingsWord).")
        }
    }

    public func summarise(title: String, thoughts: String, transcript: String) async throws -> String {
        guard isAvailable else {
            throw MurmurError.transcriptionFailed(
                reason: unavailableReason ?? "No summariser is available.")
        }
        let source = Self.source(thoughts: thoughts, transcript: transcript)
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MurmurError.transcriptionFailed(reason: "There is nothing to summarise yet.")
        }

        let chunks = Self.chunk(source, budget: Self.chunkBudget)
        let condensed: String
        if chunks.count == 1 {
            condensed = chunks[0]
        } else {
            // Summarise each stretch, then summarise those. A single pass would silently
            // drop everything past the context window, which on a long meeting means
            // losing the end, where decisions usually live.
            var parts: [String] = []
            for (index, chunk) in chunks.enumerated() {
                let session = LanguageModelSession(instructions: Self.condenseInstructions)
                parts.append(try await Self.generate(session, """
                    Part \(index + 1) of \(chunks.count) of a meeting. Note what was said, \
                    who said it, and anything decided or assigned. Keep it brief.

                    \(chunk)
                    """))
            }
            condensed = parts.joined(separator: "\n\n")
        }

        let session = LanguageModelSession(instructions: Self.summaryInstructions)
        let written = try await Self.generate(session, """
            Write the summary for a note titled "\(title)".

            \(condensed)
            """)
        return written.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Names an untitled note from what is in it.
    ///
    /// Separate from the summary rather than asked for in the same breath, because a
    /// prompt that must return two things in one reply returns neither reliably, and the
    /// title has to survive being put straight into a filename.
    public func suggestTitle(thoughts: String, transcript: String) async throws -> String {
        let source = Self.source(thoughts: thoughts, transcript: transcript)
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MurmurError.transcriptionFailed(reason: "There is nothing to name.")
        }
        let session = LanguageModelSession(instructions: Self.titleInstructions)
        let raw = try await Self.generate(session, """
            Name this note.

            \(Self.chunk(source, budget: Self.chunkBudget).first ?? source)
            """)
        guard let title = Self.cleanTitle(raw) else {
            throw MurmurError.transcriptionFailed(reason: "No title could be written.")
        }
        return title
    }

    /// Makes a model's answer usable as a title.
    ///
    /// Asked for a title, a model will sometimes wrap it in quotes, end it with a full
    /// stop, or add a line explaining its choice. None of that belongs in a note's name,
    /// and the name becomes a filename, so it is cleaned rather than trusted.
    public nonisolated static func cleanTitle(_ raw: String) -> String? {
        // First line only: the explanation, when there is one, comes after.
        var text = raw.split(separator: "\n").first.map(String.init) ?? ""
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        let quotes: Set<Character> = ["\"", "'", "\u{201C}", "\u{201D}", "\u{2018}", "\u{2019}"]
        while let first = text.first, quotes.contains(first) {
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        while let last = text.last, quotes.contains(last) {
            text = String(text.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        // A title is not a sentence.
        while let last = text.last, last == "." {
            text = String(text.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")

        guard !text.isEmpty else { return nil }
        return String(text.prefix(60)).trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Prompting

    static let titleInstructions = """
        You name notes. Reply with the title and nothing else.

        Six words at most. Name what the note is about, the way a person would say it to a \
        colleague. No quotation marks, no full stop, and never begin with "Notes on", \
        "Summary of" or "Meeting about": the reader already knows it is a note.
        """


    /// The rule that matters most: a summary nobody can trust is worse than no summary,
    /// so invention is called out explicitly rather than hoped against.
    static let summaryInstructions = """
        You write meeting summaries as clean Markdown, in this order, omitting any section \
        with nothing real to put in it. Use level three headings exactly as written here, \
        because these sit inside a larger document:

        ### Overview
        One short paragraph on what this was about and what came of it.

        ### Key points
        ### Decisions
        ### Action items
        Each action item names an owner if one was named. Write "Owner not stated" when none was.

        ### Open questions

        Rules. Never invent a decision, a number, an owner, a date, or a commitment. Use only \
        what the source says. Prefer the speaker's own words for anything specific. If the \
        source is too thin to summarise, say so in one line instead of padding.
        """

    static let condenseInstructions = """
        You condense part of a meeting transcript without interpreting it. Keep names, \
        numbers, decisions and assignments exactly as stated. Invent nothing.
        """

    /// The user's own notes lead, because they wrote them deliberately and the transcript
    /// is whatever happened to be said.
    static func source(thoughts: String, transcript: String) -> String {
        var parts: [String] = []
        let typed = thoughts.trimmingCharacters(in: .whitespacesAndNewlines)
        let heard = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { parts.append("Notes the user typed during the meeting:\n\(typed)") }
        if !heard.isEmpty { parts.append("Transcript of what was said:\n\(heard)") }
        return parts.joined(separator: "\n\n")
    }

    /// Splits on paragraph then sentence boundaries, never mid-sentence.
    ///
    /// Cutting a transcript mid-sentence hands the model half a statement, which is how a
    /// summary ends up asserting the opposite of what was said.
    static func chunk(_ text: String, budget: Int) -> [String] {
        guard text.count > budget else { return [text] }

        var chunks: [String] = []
        var current = ""
        for paragraph in text.components(separatedBy: "\n") {
            for piece in Self.split(paragraph, budget: budget) {
                if current.count + piece.count + 1 > budget, !current.isEmpty {
                    chunks.append(current)
                    current = ""
                }
                current += current.isEmpty ? piece : "\n" + piece
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks.isEmpty ? [text] : chunks
    }

    /// One paragraph, broken at sentence ends if it alone exceeds the budget.
    private static func split(_ paragraph: String, budget: Int) -> [String] {
        guard paragraph.count > budget else { return [paragraph] }
        var pieces: [String] = []
        var current = ""
        paragraph.enumerateSubstrings(in: paragraph.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence else { return }
            if current.count + sentence.count > budget, !current.isEmpty {
                pieces.append(current)
                current = ""
            }
            current += sentence
        }
        if !current.isEmpty { pieces.append(current) }
        // A single sentence longer than the budget is pathological; hand it over whole
        // rather than slicing words in half.
        return pieces.isEmpty ? [paragraph] : pieces
    }
}
