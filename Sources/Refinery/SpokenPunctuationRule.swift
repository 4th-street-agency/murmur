import Foundation

/// A word said out loud, and the mark it becomes.
public struct PunctuationCommand: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    /// What is said. Matched whole, case-insensitively, and may be several words.
    public var spoken: String
    /// What is written. Attached to the word before it when it is a closing mark.
    public var mark: String

    public init(id: UUID = UUID(), spoken: String, mark: String) {
        self.id = id
        self.spoken = spoken
        self.mark = mark
    }
}

/// Turns spoken punctuation into punctuation.
///
/// Parakeet hands back words. "Let's ship it period new line thanks Isaac" is what was
/// said, and what was meant is two lines with a full stop, so without this every take
/// arrives as one long unpunctuated run and has to be repaired by hand.
///
/// The obvious hazard is that these are also ordinary English words: "a period of time"
/// must not become "a . of time". Rather than guess, the rule refuses a command that is
/// being used as a noun, which in practice is announced by the words on either side of it:
/// a determiner in front, or "of" behind. That is a small rule that covers the phrases
/// people actually say, and anything it still gets wrong can be turned off in settings
/// without touching the rest of the pipeline.
public enum SpokenPunctuationRule {
    /// Words that make the next word a noun rather than a command.
    static let determiners: Set<String> = [
        "a", "an", "the", "this", "that", "these", "those", "each", "every", "per", "one",
        "another", "some", "any", "no",
    ]

    /// Marks that attach to the word before them rather than standing alone.
    static let closing: Set<String> = [".", ",", "?", "!", ":", ";", ")", "]", "\u{201D}"]

    public static let defaults: [PunctuationCommand] = [
        PunctuationCommand(spoken: "period", mark: "."),
        PunctuationCommand(spoken: "full stop", mark: "."),
        PunctuationCommand(spoken: "comma", mark: ","),
        PunctuationCommand(spoken: "question mark", mark: "?"),
        PunctuationCommand(spoken: "exclamation mark", mark: "!"),
        PunctuationCommand(spoken: "exclamation point", mark: "!"),
        PunctuationCommand(spoken: "colon", mark: ":"),
        PunctuationCommand(spoken: "semicolon", mark: ";"),
        PunctuationCommand(spoken: "new line", mark: "\n"),
        PunctuationCommand(spoken: "new paragraph", mark: "\n\n"),
        PunctuationCommand(spoken: "open paren", mark: "("),
        PunctuationCommand(spoken: "close paren", mark: ")"),
    ]

    public static func apply(_ text: String, commands: [PunctuationCommand]) -> String {
        guard !text.isEmpty, !commands.isEmpty else { return text }

        // Grouped by the word they start with, and longest first within a group, so
        // "question mark" is tried before "mark" ever could be and a two-word command is
        // never half-consumed by a one-word one.
        //
        // Grouped rather than scanned because almost every word in a take starts no
        // command at all: this turns twelve comparisons per word into one lookup that
        // usually finds nothing.
        var byFirstWord: [String: [(spoken: [String], mark: String)]] = [:]
        for command in commands {
            let spoken = command.spoken.lowercased().split(separator: " ").map(String.init)
            guard let first = spoken.first else { continue }
            byFirstWord[first, default: []].append((spoken, command.mark))
        }
        for key in byFirstWord.keys {
            byFirstWord[key]?.sort { $0.spoken.count > $1.spoken.count }
        }

        let words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        // Stripped and lowercased once per word, not once per word per command. Doing it
        // inside the loop measured 4.6ms on a six hundred word take, which is most of the
        // budget for the whole pipeline spent deciding that "sentence" is not "semicolon".
        let bared = words.map(bare)

        var out: [String] = []
        var index = 0

        while index < words.count {
            var matched = false
            for command in byFirstWord[bared[index]] ?? [] {
                let end = index + command.spoken.count
                guard end <= words.count, follows(command.spoken, in: bared, from: index) else {
                    continue
                }
                guard !isBeingUsedAsANoun(bared, at: index, through: end) else { continue }
                append(command.mark, to: &out)
                index = end
                matched = true
                break
            }
            if !matched {
                out.append(words[index])
                index += 1
            }
        }
        return out.joined(separator: " ")
    }

    /// Whether the words from `start` are exactly this command, compared in place.
    ///
    /// Element by element rather than by slicing into an array, which allocated once per
    /// command per word for an answer that is almost always no.
    private static func follows(_ spoken: [String], in bared: [String], from start: Int) -> Bool {
        for offset in 0..<spoken.count where bared[start + offset] != spoken[offset] {
            return false
        }
        return true
    }

    /// Built once. `CharacterSet.alphanumerics.inverted` is not free, and this used to be
    /// evaluated for every word of every take.
    private static let notAlphanumeric = CharacterSet.alphanumerics.inverted

    /// The word with any punctuation already attached taken off, lowercased.
    private static func bare(_ word: String) -> String {
        word.trimmingCharacters(in: notAlphanumeric).lowercased()
    }

    /// Whether the words around this one say it is a thing rather than an instruction.
    ///
    /// "a period of time", "the comma", "each colon". Both sides are checked because only
    /// one of them is present in most of the phrases that go wrong.
    private static func isBeingUsedAsANoun(
        _ bared: [String], at start: Int, through end: Int
    ) -> Bool {
        if start > 0, determiners.contains(bared[start - 1]) { return true }
        if end < bared.count, bared[end] == "of" { return true }
        return false
    }

    /// Puts a mark in, joined to the word before it when it is the kind that attaches.
    private static func append(_ mark: String, to out: inout [String]) {
        guard let last = out.last, closing.contains(mark) else {
            out.append(mark)
            return
        }
        // Not onto a word that already ends in punctuation: "wait. period" should not
        // produce "wait.." Two marks in a row is always the speaker repeating themselves.
        if let final = last.unicodeScalars.last, CharacterSet.punctuationCharacters.contains(final) {
            return
        }
        out[out.count - 1] = last + mark
    }
}
