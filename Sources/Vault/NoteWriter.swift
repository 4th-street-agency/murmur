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
    /// The finished deliverable, written from the thoughts and the transcript together.
    public var summary: String

    public init(
        title: String = "",
        startedAt: Date = Date(),
        thoughts: String = "",
        transcript: String = "",
        summary: String = ""
    ) {
        self.title = title
        self.startedAt = startedAt
        self.thoughts = thoughts
        self.transcript = transcript
        self.summary = summary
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

    /// Every saved note, newest first.
    public func list() -> [Note] {
        let folder = root.appendingPathComponent("notes", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "md" }
            .compactMap { Self.parse((try? String(contentsOf: $0, encoding: .utf8)) ?? "") }
            .sorted { $0.startedAt > $1.startedAt }
    }

    /// Reads a note back from its Markdown, so what was saved is what reopens.
    ///
    /// The file is the source of truth rather than a sidecar database: a note edited in
    /// Obsidian and reopened here has to show the edit.
    public static func parse(_ markdown: String) -> Note? {
        guard markdown.hasPrefix("---") else { return nil }
        var note = Note()
        let lines = markdown.components(separatedBy: "\n")
        var index = 1
        while index < lines.count, lines[index] != "---" {
            let line = lines[index]
            if line.hasPrefix("title: ") { note.title = String(line.dropFirst(7)) }
            if line.hasPrefix("date: ") {
                note.startedAt = ISO8601DateFormatter().date(from: String(line.dropFirst(6))) ?? Date()
            }
            index += 1
        }
        var section = ""
        var body: [String: [String]] = [:]
        for line in lines[min(index + 1, lines.count)...] {
            // Only the note's own three headings start a section. Treating any level two
            // heading as a boundary silently truncated every note started from a template,
            // because a template body is full of them: "## Who they are" would end the
            // thoughts and everything after it was dropped on the next save.
            if line.hasPrefix("## "), Self.sectionNames.contains(String(line.dropFirst(3))) {
                section = String(line.dropFirst(3))
                continue
            }
            if !section.isEmpty { body[section, default: []].append(line) }
        }
        func text(_ key: String) -> String {
            (body[key] ?? []).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        note.summary = text("Summary")
        note.thoughts = text("My thoughts")
        note.transcript = text("Transcript")
        return note
    }

    /// The headings that divide a note file. Everything else at any level is content.
    static let sectionNames: Set<String> = ["Summary", "My thoughts", "Transcript"]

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
        if !note.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out += "\n## Summary\n\n\(note.summary)\n"
        }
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
