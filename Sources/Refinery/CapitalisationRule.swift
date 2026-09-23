import Foundation

/// Capitalises what a transcript leaves in lower case.
///
/// Safe whatever the recogniser does, which is why it is on by default. A model that
/// already capitalises its sentences gives this rule nothing to change, and one that does
/// not gives it everything; either way the rule only ever raises the case of a letter that
/// begins the take or follows a full stop, and never lowers anything. A proper noun in the
/// middle of a sentence is left to the vocabulary list, which is where the user has already
/// said how their own words are spelled.
public enum CapitalisationRule {
    public static func apply(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var characters = Array(text)

        // True until the first letter is seen, then again after every sentence ending.
        var startsSentence = true
        for index in characters.indices {
            let character = characters[index]
            if startsSentence, character.isLetter {
                characters[index] = Character(character.uppercased())
                startsSentence = false
                continue
            }
            if character == "\n" {
                startsSentence = true
            } else if character == "." || character == "!" || character == "?" {
                // Only when something separates it from what follows. A full stop with a
                // letter hard against it is an abbreviation and a full stop against a
                // digit is a decimal: "i.e." came out as "i.E." and "1.5" as "1.5" only by
                // luck. The end of the text counts as a separator.
                let next = characters.index(after: index)
                startsSentence = next == characters.endIndex || characters[next].isWhitespace
            } else if !character.isWhitespace, character != "\"", character != "'",
                      character != "(", character != "\u{201C}" {
                // Anything else that is not an opening mark ends the run: a comma or a
                // digit means we are inside a sentence, not at the start of one.
                startsSentence = false
            }
        }

        return standaloneI(in: String(characters))
    }

    /// The pronoun, which is the one word a recogniser gets wrong often enough to be worth
    /// naming. Only on its own or before an apostrophe, so "i.e." and "wifi" are untouched.
    private static func standaloneI(in text: String) -> String {
        guard let pattern = try? NSRegularExpression(
            pattern: "\\bi\\b(?!\\.)", options: []
        ) else { return text }
        let whole = NSRange(text.startIndex..., in: text)
        return pattern.stringByReplacingMatches(in: text, range: whole, withTemplate: "I")
    }
}
