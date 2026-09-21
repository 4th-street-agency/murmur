import Foundation
import MurmurCore

/// Templates, kept in the vault as Markdown rather than in the app's settings.
///
/// They used to live in `settings.json` under Application Support, which meant a template
/// written on the Mac could never reach the phone: the settings file is not in the folder
/// the two devices share. A template is Markdown with a name on it, so it belongs in the
/// vault next to the notes it shapes, where any editor can change it and the sync the user
/// already runs carries it.
public actor TemplateStore {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public nonisolated var folder: URL {
        root.appendingPathComponent("templates", isDirectory: true)
    }

    /// Every template, by name.
    public func list() -> [NoteTemplate] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "md" }
            .compactMap { Self.parse((try? String(contentsOf: $0, encoding: .utf8)) ?? "") }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Writes a template, removing the file it used to live in when it has been renamed.
    @discardableResult
    public func save(_ template: NoteTemplate) throws -> URL {
        let file = folder.appendingPathComponent(Self.filename(for: template))
        guard let data = Self.markdown(for: template).data(using: .utf8) else {
            throw MurmurError.vaultUnavailable(reason: "could not encode the template")
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            throw MurmurError.vaultUnavailable(reason: error.localizedDescription)
        }
        // The filename comes from the name, so renaming writes a new file. Without this
        // the old one stays and the template appears twice, under both names.
        // Compared by filename, not by URL. `contentsOfDirectory` hands back paths that
        // do not compare equal to the one just written, `/var` against `/private/var`,
        // so a URL comparison treated the new file as an old one and deleted it.
        for other in (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)) ?? []
            where other.lastPathComponent != file.lastPathComponent {
            guard other.pathExtension == "md",
                  let existing = Self.parse((try? String(contentsOf: other, encoding: .utf8)) ?? ""),
                  existing.id == template.id
            else { continue }
            try? FileManager.default.removeItem(at: other)
        }
        return file
    }

    public func delete(_ template: NoteTemplate) throws {
        for file in (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)) ?? [] {
            guard file.pathExtension == "md",
                  let existing = Self.parse((try? String(contentsOf: file, encoding: .utf8)) ?? ""),
                  existing.id == template.id
            else { continue }
            do {
                try FileManager.default.removeItem(at: file)
            } catch {
                throw MurmurError.vaultUnavailable(reason: error.localizedDescription)
            }
        }
    }

    /// Fills an empty vault with a starting set, and says whether it did.
    ///
    /// Only when the folder holds nothing. A user who has deleted every template meant to,
    /// and putting them back on the next launch would be the app arguing with them, so the
    /// folder's existence is what marks the job done rather than its contents.
    @discardableResult
    public func seedIfMissing(with templates: [NoteTemplate]) throws -> Bool {
        guard !FileManager.default.fileExists(atPath: folder.path) else { return false }
        for template in templates { try save(template) }
        return true
    }

    // MARK: - The file format

    public static func markdown(for template: NoteTemplate) -> String {
        var front = """
        ---
        type: template
        id: \(template.id.uuidString)
        name: \(template.name)
        """
        if !template.titleHints.isEmpty {
            front += "\nhints: " + template.titleHints.joined(separator: ", ")
        }
        return front + "\n---\n\n" + template.body
    }

    public static func parse(_ markdown: String) -> NoteTemplate? {
        guard markdown.hasPrefix("---") else { return nil }
        let lines = markdown.components(separatedBy: "\n")
        var id: UUID?
        var name = ""
        var hints: [String] = []
        var index = 1
        while index < lines.count, lines[index] != "---" {
            let line = lines[index]
            if line.hasPrefix("id: ") { id = UUID(uuidString: String(line.dropFirst(4))) }
            if line.hasPrefix("name: ") { name = String(line.dropFirst(6)) }
            if line.hasPrefix("hints: ") {
                hints = String(line.dropFirst(7))
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
            index += 1
        }
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }

        // Everything after the front matter is the template, kept exactly: a template is
        // Markdown, and its own headings are content rather than structure.
        let body = lines[min(index + 1, lines.count)...]
            .joined(separator: "\n")
            .trimmingCharacters(in: .newlines)

        // A template written by hand in an editor will have no id. Giving it one here
        // rather than refusing it means a file dropped into the folder simply works.
        return NoteTemplate(id: id ?? UUID(), name: name, titleHints: hints, body: body)
    }

    static func filename(for template: NoteTemplate) -> String {
        let allowed = template.name.lowercased().map { character -> Character in
            character.isLetter || character.isNumber ? character : "-"
        }
        let slug = String(allowed)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
        return (slug.isEmpty ? "template" : String(slug.prefix(60))) + ".md"
    }
}
