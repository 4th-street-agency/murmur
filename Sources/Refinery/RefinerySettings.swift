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

    public static let defaultFillers = ["um", "uh", "er", "ah", "erm", "mm"]

    public init(
        removesFillers: Bool = true,
        fillers: [String] = RefinerySettings.defaultFillers,
        snippets: [SnippetEntry] = [],
        vocabulary: [VocabularyEntry] = [],
        appliesInverseTextNormalization: Bool = false
    ) {
        self.removesFillers = removesFillers
        self.fillers = fillers
        self.snippets = snippets
        self.vocabulary = vocabulary
        self.appliesInverseTextNormalization = appliesInverseTextNormalization
    }
}
