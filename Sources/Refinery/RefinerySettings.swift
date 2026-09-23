import Foundation

/// A spoken form and the written form it should become.
public struct VocabularyEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var spoken: String
    public var written: String

    public init(id: UUID = UUID(), spoken: String, written: String) {
        self.id = id
        self.spoken = spoken
        self.written = written
    }
}

/// A spoken cue and the text it expands into.
public struct SnippetEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var cue: String
    public var expansion: String

    public init(id: UUID = UUID(), cue: String, expansion: String) {
        self.id = id
        self.cue = cue
        self.expansion = expansion
    }
}

public struct RefinerySettings: Codable, Sendable, Equatable {
    public var removesFillers: Bool
    /// Deliberately excludes words that are also ordinary English (`like`, `so`, `right`).
    /// Removing those changes meaning rather than tidying delivery.
    public var fillers: [String]
    public var snippets: [SnippetEntry]
    public var vocabulary: [VocabularyEntry]
    /// Off by default. Measured regressions are recorded in spec section 1.4: ITN turns
    /// "four th street agency" into "4 th street agency" and mangles phone numbers.
    public var appliesInverseTextNormalization: Bool
    /// Turn spoken punctuation into punctuation: "period" into ".", "new line" into one.
    public var appliesSpokenPunctuation: Bool
    /// What the spoken words are. Editable, because these are also ordinary English and
    /// which ones are safe depends on what a person talks about all day.
    public var punctuation: [PunctuationCommand]
    /// Capitalise the first word of the take and of every sentence after it.
    public var capitalisesSentences: Bool

    public static let defaultFillers = ["um", "uh", "er", "ah", "erm", "mm"]

    public init(
        removesFillers: Bool = true,
        fillers: [String] = RefinerySettings.defaultFillers,
        snippets: [SnippetEntry] = [],
        vocabulary: [VocabularyEntry] = [],
        appliesInverseTextNormalization: Bool = false,
        appliesSpokenPunctuation: Bool = true,
        punctuation: [PunctuationCommand] = SpokenPunctuationRule.defaults,
        capitalisesSentences: Bool = true
    ) {
        self.removesFillers = removesFillers
        self.fillers = fillers
        self.snippets = snippets
        self.vocabulary = vocabulary
        self.appliesInverseTextNormalization = appliesInverseTextNormalization
        self.appliesSpokenPunctuation = appliesSpokenPunctuation
        self.punctuation = punctuation
        self.capitalisesSentences = capitalisesSentences
    }

    /// Decodes a file written by any earlier version.
    ///
    /// Every absent key falls back to its default instead of throwing. This is not a
    /// nicety: `SettingsStore` treats an unreadable file as no file, moves it aside and
    /// hands back defaults, so one missing key used to cost the user their vault
    /// location, their vocabulary, their folders and their calendar choices. Adding a
    /// field to this type was a breaking change and nothing said so.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = RefinerySettings()
        self.init(
            removesFillers: try container.decodeIfPresent(Bool.self, forKey: .removesFillers)
                ?? defaults.removesFillers,
            fillers: try container.decodeIfPresent([String].self, forKey: .fillers) ?? defaults.fillers,
            snippets: try container.decodeIfPresent([SnippetEntry].self, forKey: .snippets) ?? defaults.snippets,
            vocabulary: try container.decodeIfPresent([VocabularyEntry].self, forKey: .vocabulary) ?? defaults.vocabulary,
            appliesInverseTextNormalization: try container.decodeIfPresent(
                Bool.self, forKey: .appliesInverseTextNormalization)
                ?? defaults.appliesInverseTextNormalization,
            appliesSpokenPunctuation: try container.decodeIfPresent(
                Bool.self, forKey: .appliesSpokenPunctuation) ?? defaults.appliesSpokenPunctuation,
            punctuation: try container.decodeIfPresent(
                [PunctuationCommand].self, forKey: .punctuation) ?? defaults.punctuation,
            capitalisesSentences: try container.decodeIfPresent(
                Bool.self, forKey: .capitalisesSentences) ?? defaults.capitalisesSentences
        )
    }
}
