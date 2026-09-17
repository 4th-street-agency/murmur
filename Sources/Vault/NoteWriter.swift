import Foundation
import MurmurCore

/// A meeting note: what you typed, and what was said.
public struct Note: Sendable, Equatable {
    public var title: String
    public var startedAt: Date
    /// Markdown, typed by the user.
    public var thoughts: String
    /// Transcribed from the captured audio.
    public var transcript: String

    public init(
        title: String = "",
        startedAt: Date = Date(),
        thoughts: String = "",
        transcript: String = ""
    ) {
        self.title = title
        self.startedAt = startedAt
        self.thoughts = thoughts
        self.transcript = transcript
    }

    /// What the file is called when the note has no title yet.
    public static let untitled = "Untitled note"

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.untitled : trimmed
    }
}

/// Writes notes into the vault as plain Markdown.
///
/// An actor for the same reason `VaultWriter` is one: the notetaker autosaves while a
/// recording is being transcribed, so two writes can overlap, and a half-written note is
/// worse than a late one.
public actor NoteWriter {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// Where a note lives. Stable for a given note, so re-saving overwrites rather than
    /// littering the folder with one file per keystroke.
    public nonisolated func url(for note: Note) -> URL {
        let day = DateFormatter()
        day.calendar = Calendar(identifier: .gregorian)
        day.dateFormat = "yyyy-MM-dd-HHmm"
        let stamp = day.string(from: note.startedAt)
        return root
            .appendingPathComponent("notes", isDirectory: true)
            .appendingPathComponent("\(stamp)-\(Self.slug(note.displayTitle)).md")
    }

    @discardableResult
    public func save(_ note: Note) throws -> URL {
        let file = url(for: note)
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            throw MurmurError.vaultUnavailable(reason: error.localizedDescription)
        }
        guard let data = Self.markdown(for: note).data(using: .utf8) else {
            throw MurmurError.vaultUnavailable(reason: "could not encode the note")
        }
        do {
            try data.write(to: file, options: .atomic)
        } catch {
            throw MurmurError.vaultUnavailable(reason: error.localizedDescription)
        }
        return file
    }

    public static func markdown(for note: Note) -> String {
        let stamp = ISO8601DateFormatter().string(from: note.startedAt)
        var out = """
        ---
        type: note
        title: \(note.displayTitle)
        date: \(stamp)
        ---

        # \(note.displayTitle)

        """
        if !note.thoughts.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out += "\n## My thoughts\n\n\(note.thoughts)\n"
        }
        if !note.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out += "\n## Transcript\n\n\(note.transcript)\n"
        }
        return out
    }

    /// A filename-safe version of the title.
    static func slug(_ title: String) -> String {
        let allowed = title.lowercased().map { character -> Character in
            character.isLetter || character.isNumber ? character : "-"
        }
        let collapsed = String(allowed)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
        return collapsed.isEmpty ? "note" : String(collapsed.prefix(60))
    }
}
