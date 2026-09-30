import Foundation
import MurmurCore

/// A meeting note: what you typed, and what was said.
public struct Note: Sendable, Equatable, Identifiable {
    public var title: String
    public var startedAt: Date
    /// Markdown, typed by the user.
    public var thoughts: String
    /// Transcribed from the captured audio.
    public var transcript: String
    /// The finished deliverable, written from the thoughts and the transcript together.
    public var summary: String
    /// Free-form labels, stored in the note's own front matter so they travel with the
    /// file rather than living in a database this app would have to be running to read.
    public var tags: [String]
    /// The template this note was shaped by, kept so the note can say what it is and so
    /// re-picking the same style is a no-op rather than a second copy of its headings.
    public var style: String?
    /// The subfolder this note sits in, or nil when it sits loose in the vault. Derived
    /// from where the file actually is, never from its contents, so a note dragged
    /// between folders in Finder is in the folder Finder says it is in.
    public var folder: String?
    /// Where this note was last read from or written to.
    ///
    /// Kept so a retitle or a move can delete the file it came from. Without it the
    /// filename, which is built from the title, would fork on every rename and the vault
    /// would accumulate a copy of the note under each name it ever had.
    public var fileURL: URL?

    public init(
        title: String = "",
        startedAt: Date = Date(),
        thoughts: String = "",
        transcript: String = "",
        summary: String = "",
        tags: [String] = [],
        style: String? = nil,
        folder: String? = nil,
        fileURL: URL? = nil
    ) {
        self.title = title
        self.startedAt = startedAt
        self.thoughts = thoughts
        self.transcript = transcript
        self.summary = summary
        self.tags = tags
        self.style = style
        self.folder = folder
        self.fileURL = fileURL
    }

    /// Stable enough to select a row by.
    ///
    /// The file's path when the note has one, because that is what actually distinguishes
    /// two notes. The timestamp alone does not: the filename is stamped to the minute, so
    /// two notes started in the same minute already share one.
    public var id: String {
        fileURL?.standardizedFileURL.path ?? "unsaved-\(startedAt.timeIntervalSince1970)"
    }

    /// Whether there is anything here worth writing to disk.
    ///
    /// Autosave asks this before it writes: a note opened and abandoned without a
    /// keystroke should leave nothing behind.
    public var hasContent: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !thoughts.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !transcript.isEmpty
            || !summary.isEmpty
    }

    /// Everything a search should look through, lowercased once.
    public var searchText: String {
        ([title, thoughts, transcript, summary] + tags).joined(separator: "\n").lowercased()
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
        var directory = notesRoot
        if let folder = note.folder, !folder.isEmpty {
            directory = directory.appendingPathComponent(folder, isDirectory: true)
        }
        return directory.appendingPathComponent("\(stamp)-\(Self.slug(note.displayTitle)).md")
    }

    /// Where this note should be written without landing on another one.
    ///
    /// A filename is the title and a timestamp stamped to the minute, so two notes sharing
    /// a title in the same minute compute the same path, and the default title is "Untitled
    /// note". Writing straight to that path put the second note over the first and the
    /// first was gone: two blank notes started a few seconds apart, and one of them never
    /// existed. Retitling onto a name another note already had did the same.
    ///
    /// A note keeps its own file, which is what autosave depends on: saving the open note
    /// twenty times must not leave twenty copies.
    func freeURL(for note: Note) -> URL {
        let wanted = url(for: note)
        let manager = FileManager.default
        guard manager.fileExists(atPath: wanted.path) else { return wanted }
        // Its own file, being written again.
        if let existing = note.fileURL,
           existing.standardizedFileURL.lastPathComponent == wanted.lastPathComponent,
           existing.standardizedFileURL.deletingLastPathComponent().lastPathComponent
               == wanted.deletingLastPathComponent().lastPathComponent {
            return wanted
        }
        let directory = wanted.deletingLastPathComponent()
        let base = wanted.deletingPathExtension().lastPathComponent
        for suffix in 2...999 {
            let candidate = directory.appendingPathComponent("\(base)-\(suffix).md")
            if !manager.fileExists(atPath: candidate.path) { return candidate }
        }
        return wanted
    }

    public nonisolated var notesRoot: URL {
        root.appendingPathComponent("notes", isDirectory: true)
    }

    @discardableResult
    public func save(_ note: Note) throws -> URL {
        let file = freeURL(for: note)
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
        // The filename is built from the title and the folder, so retitling a note or
        // moving it computes a different path. Without this the old file stays where it
        // was and the note appears twice in the list, once under each name it has held.
        if let previous = note.fileURL, previous.standardizedFileURL != file.standardizedFileURL {
            try? FileManager.default.removeItem(at: previous)
        }
        return file
    }

    /// Moves a note out of the vault, into a hidden folder beside it.
    ///
    /// Not a deletion. The vault is a folder of the user's own files, and iOS has no Trash
    /// to put them in, so a note goes to `notes/.trash` and stays there: recoverable in
    /// Files, invisible to this app because `folderNames` skips dot-prefixed directories
    /// and `list` only reads files directly inside `notes` and its folders.
    ///
    /// Returns where it went, or nil when there was no file to move.
    @discardableResult
    public func delete(_ note: Note) throws -> URL? {
        let file = note.fileURL ?? url(for: note)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }

        let trash = notesRoot.appendingPathComponent(".trash", isDirectory: true)
        var destination = trash.appendingPathComponent(file.lastPathComponent)
        // Deleting two notes that share a filename must not lose the first one, and a
        // filename stamped to the minute makes that collision ordinary rather than rare.
        if FileManager.default.fileExists(atPath: destination.path) {
            destination = trash.appendingPathComponent(
                "\(UUID().uuidString.prefix(8))-\(file.lastPathComponent)")
        }
        do {
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: file, to: destination)
        } catch {
            throw MurmurError.vaultUnavailable(reason: error.localizedDescription)
        }
        return destination
    }

    /// The vault's folders, by the only definition that survives being edited elsewhere:
    /// a directory inside `notes`.
    public func folderNames() -> [String] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: notesRoot, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return entries
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Creates a folder and returns the name it actually got on disk.
    @discardableResult
    public func createFolder(named raw: String) throws -> String {
        let name = Self.folderName(raw)
        do {
            try FileManager.default.createDirectory(
                at: notesRoot.appendingPathComponent(name, isDirectory: true),
                withIntermediateDirectories: true)
        } catch {
            throw MurmurError.vaultUnavailable(reason: error.localizedDescription)
        }
        return name
    }

    /// A directory name that is readable in Finder rather than slugged.
    ///
    /// A folder is something the user named and will see in their own file browser, so
    /// "Client work" stays "Client work". Only the two characters a path cannot carry are
    /// replaced.
    public nonisolated static func folderName(_ raw: String) -> String {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? "Folder" : String(cleaned.prefix(60))
    }

    /// Every saved note, newest first, from the vault root and one level of folders.
    ///
    /// One level deep on purpose. A folder is a shelf, not a filing cabinet, and a
    /// recursive walk would let a synced vault with a deep tree in it turn opening the
    /// app into a disk crawl.
    public func list() -> [Note] {
        var out = notes(in: notesRoot, folder: nil)
        for name in folderNames() {
            out += notes(in: notesRoot.appendingPathComponent(name, isDirectory: true), folder: name)
        }
        return out.sorted { $0.startedAt > $1.startedAt }
    }

    private func notes(in directory: URL, folder: String?) -> [Note] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "md" }.compactMap { file in
            guard var note = Self.parse((try? String(contentsOf: file, encoding: .utf8)) ?? "")
            else { return nil }
            note.folder = folder
            note.fileURL = file
            return note
        }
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
            if line.hasPrefix("tags: ") { note.tags = Self.tags(from: String(line.dropFirst(6))) }
            if line.hasPrefix("style: ") { note.style = String(line.dropFirst(7)) }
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
        var front = """
        ---
        type: note
        title: \(note.displayTitle)
        date: \(stamp)
        """
        if !note.tags.isEmpty { front += "\ntags: " + note.tags.joined(separator: ", ") }
        if let style = note.style, !style.isEmpty { front += "\nstyle: " + style }
        return front + "\n---\n\n" + shareable(note)
    }

    /// The note on its own, without the front matter the vault keeps.
    ///
    /// What you would paste into a message. The `type:` and `date:` lines above are how
    /// this app finds a note again; to anyone being sent one they are clutter at the top
    /// of the page, and in most editors they are a table.
    public static func shareable(_ note: Note) -> String {
        var out = "# \(note.displayTitle)\n"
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

    /// Splits a front-matter tag list, dropping blanks and a leading hash.
    ///
    /// The hash is tolerated because a vault shared with Obsidian will have `#client` in
    /// it, and a tag that reads the same to a person should match the same here.
    public nonisolated static func tags(from raw: String) -> [String] {
        raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
            .filter { !$0.isEmpty }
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
