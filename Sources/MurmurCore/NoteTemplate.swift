import Foundation

/// A starting shape for a note.
///
/// A discovery call and a brainstorm want different things written down, and the moment to
/// decide that is before the meeting starts, not while someone is talking. The body is
/// plain Markdown the user can edit, because the template is a head start rather than a
/// form to fill in.
public struct NoteTemplate: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    /// Words in a meeting title that suggest this template. Matched case-insensitively.
    public var titleHints: [String]
    public var body: String

    public init(id: UUID = UUID(), name: String, titleHints: [String] = [], body: String) {
        self.id = id
        self.name = name
        self.titleHints = titleHints
        self.body = body
    }

    /// The template whose hints best match a meeting title, if any is a clear fit.
    ///
    /// Longest hint wins, so "discovery call" beats a bare "call". Returns nil rather than
    /// guessing when nothing matches: an unasked-for template is worse than a blank note,
    /// because the user has to read it before deleting it.
    public static func suggested(for title: String, from templates: [NoteTemplate]) -> NoteTemplate? {
        let haystack = title.lowercased()
        var best: (template: NoteTemplate, length: Int)?
        for template in templates {
            for hint in template.titleHints {
                let needle = hint.lowercased()
                guard !needle.isEmpty, haystack.contains(needle) else { continue }
                if best == nil || needle.count > best!.length {
                    best = (template, needle.count)
                }
            }
        }
        return best?.template
    }

    public static let blank = NoteTemplate(name: "Blank", body: "")

    /// Shipped defaults. Every one is a set of prompts, not prose, because a template is
    /// read at speed while someone is already speaking.
    public static let defaults: [NoteTemplate] = [
        blank,
        NoteTemplate(
            name: "Discovery call",
            titleHints: ["discovery", "intro call", "intro", "consult", "kickoff", "kick-off"],
            body: """
                ## Who they are
                -

                ## What they are trying to do
                -

                ## What is in the way
                -

                ## What they have tried
                -

                ## Budget and timeline
                -

                ## Who decides
                -

                ## Next step
                -
                """
        ),
        NoteTemplate(
            name: "Brainstorm",
            titleHints: ["brainstorm", "ideation", "workshop", "jam"],
            body: """
                ## Question we are answering
                -

                ## Ideas
                -

                ## Themes
                -

                ## Worth pursuing
                -

                ## Parked
                -
                """
        ),
        NoteTemplate(
            name: "Client check-in",
            titleHints: ["check-in", "check in", "status", "weekly", "sync", "standup"],
            body: """
                ## Since last time
                -

                ## In flight
                -

                ## Blocked
                -

                ## Decisions needed
                -

                ## Next
                -
                """
        ),
        NoteTemplate(
            name: "One on one",
            titleHints: ["1:1", "one on one", "1 on 1"],
            body: """
                ## How they are doing
                -

                ## What they are working on
                -

                ## What they need from me
                -

                ## Feedback
                -

                ## Follow up
                -
                """
        ),
        NoteTemplate(
            name: "Interview",
            titleHints: ["interview", "screen", "candidate"],
            body: """
                ## Background
                -

                ## Relevant experience
                -

                ## How they think
                -

                ## Questions they asked
                -

                ## Verdict
                -
                """
        ),
    ]
}
