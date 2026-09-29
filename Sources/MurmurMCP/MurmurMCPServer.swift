import Foundation
import MurmurCore
import Vault

/// Murmur's vault, offered to agents over the Model Context Protocol.
///
/// Reads the folder of Markdown files directly rather than talking to the running app.
/// The vault is the product: a note is a file, and a file can be read whether or not
/// Murmur happens to be open. That also means no port, no lifecycle to coordinate, and
/// nothing that stops working when the app is quit.
///
/// Pure in and out: a request goes in as a dictionary and a response comes back as one, so
/// the whole protocol is exercised in tests without a pipe or a process.
public struct MurmurMCPServer: Sendable {
    public static let version = "0.1.0"
    /// The revision of the protocol this speaks.
    public static let protocolVersion = "2024-11-05"

    private let root: URL

    public init(vault: URL) { self.root = vault }

    /// Handles one request. Nil means the message needs no reply, which is what a
    /// notification is.
    public func handle(_ message: [String: Any]) async -> [String: Any]? {
        let method = message["method"] as? String ?? ""
        let id = message["id"]

        // A notification has no id and takes no answer. Replying to one is a protocol
        // error that some clients report and others silently hang on.
        guard id != nil else { return nil }

        switch method {
        case "initialize":
            return reply(id, [
                "protocolVersion": Self.protocolVersion,
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "murmur", "version": Self.version],
            ])
        case "tools/list":
            return reply(id, ["tools": Tool.all.map(\.schema)])
        case "tools/call":
            let params = message["params"] as? [String: Any] ?? [:]
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            guard let tool = Tool.all.first(where: { $0.name == name }) else {
                return error(id, code: -32602, "No tool called \(name).")
            }
            do {
                return reply(id, ["content": [["type": "text", "text": try await run(tool, arguments)]]])
            } catch {
                // Reported as a tool result rather than a protocol error, which is what
                // lets an agent read what went wrong and try something else.
                return reply(id, [
                    "isError": true,
                    "content": [["type": "text", "text": error.localizedDescription]],
                ])
            }
        default:
            return error(id, code: -32601, "No method called \(method).")
        }
    }

    // MARK: - The tools

    public struct Tool {
        public let name: String
        public let summary: String
        public let properties: [String: Any]
        public let required: [String]

        var schema: [String: Any] {
            [
                "name": name,
                "description": summary,
                "inputSchema": [
                    "type": "object",
                    "properties": properties,
                    "required": required,
                ],
            ]
        }

        static func string(_ description: String) -> [String: Any] {
            ["type": "string", "description": description]
        }

        public static var all: [Tool] { [
            Tool(name: "search_notes",
                 summary: "Search the notes by words in the title, body, transcript or tags. "
                     + "A #tag searches tags. Returns titles, dates and paths.",
                 properties: ["query": string("What to look for. A #tag matches tags."),
                              "limit": ["type": "integer", "description": "At most this many, default 20."]],
                 required: ["query"]),
            Tool(name: "read_note",
                 summary: "The whole of one note: its thoughts, its transcript and its summary.",
                 properties: ["path": string("The note's path, as search_notes returns it.")],
                 required: ["path"]),
            Tool(name: "list_notes",
                 summary: "Recent notes, newest first, optionally from one folder.",
                 properties: ["folder": string("Only notes in this folder."),
                              "limit": ["type": "integer", "description": "At most this many, default 20."]],
                 required: []),
            Tool(name: "list_folders",
                 summary: "The folders in the vault.",
                 properties: [:], required: []),
            Tool(name: "create_note",
                 summary: "Write a new note into the vault. Only ever adds: it will not "
                     + "overwrite or delete anything that is already there.",
                 properties: ["title": string("The note's title."),
                              "body": string("Markdown, written into the note's thoughts."),
                              "folder": string("A folder to file it in. Optional."),
                              "tags": ["type": "array", "items": ["type": "string"],
                                       "description": "Tags, without the hash."]],
                 required: ["title", "body"]),
        ] }
    }

    private func run(_ tool: Tool, _ arguments: [String: Any]) async throws -> String {
        let writer = NoteWriter(root: root)
        switch tool.name {
        case "search_notes":
            let query = arguments["query"] as? String ?? ""
            let limit = arguments["limit"] as? Int ?? 20
            let found = NoteSearch.filter(await writer.list(), query: query)
            return list(found.prefix(limit).map { $0 }, empty: "Nothing matches \(query).")
        case "read_note":
            guard let path = arguments["path"] as? String else { throw Complaint("A path is required.") }
            guard let note = await writer.list().first(where: { $0.fileURL?.path == path })
            else { throw Complaint("No note at \(path).") }
            return whole(note)
        case "list_notes":
            let limit = arguments["limit"] as? Int ?? 20
            var notes = await writer.list()
            if let folder = arguments["folder"] as? String {
                notes = notes.filter { $0.folder == folder }
            }
            return list(notes.prefix(limit).map { $0 }, empty: "The vault has no notes yet.")
        case "list_folders":
            let folders = await writer.folderNames()
            return folders.isEmpty ? "The vault has no folders." : folders.joined(separator: "\n")
        case "create_note":
            guard let title = arguments["title"] as? String, !title.isEmpty else {
                throw Complaint("A title is required.")
            }
            var note = Note()
            note.title = title
            note.thoughts = arguments["body"] as? String ?? ""
            note.folder = arguments["folder"] as? String
            note.tags = (arguments["tags"] as? [String]) ?? []
            let url = try await writer.save(note)
            return "Written to \(url.path)"
        default:
            throw Complaint("No tool called \(tool.name).")
        }
    }

    // MARK: - Shapes

    private func list(_ notes: [Note], empty: String) -> String {
        guard !notes.isEmpty else { return empty }
        return notes.map { note in
            var line = "\(note.displayTitle)  \(Self.day.string(from: note.startedAt))"
            if let folder = note.folder { line += "  in \(folder)" }
            if !note.tags.isEmpty { line += "  " + note.tags.map { "#\($0)" }.joined(separator: " ") }
            line += "\n  \(note.fileURL?.path ?? "(unsaved)")"
            return line
        }.joined(separator: "\n")
    }

    private func whole(_ note: Note) -> String {
        var out = "# \(note.displayTitle)\n\(Self.day.string(from: note.startedAt))"
        if let folder = note.folder { out += "  in \(folder)" }
        if !note.tags.isEmpty { out += "  " + note.tags.map { "#\($0)" }.joined(separator: " ") }
        for (heading, body) in [("Thoughts", note.thoughts), ("Transcript", note.transcript),
                                ("Summary", note.summary)] where !body.isEmpty {
            out += "\n\n## \(heading)\n\(body)"
        }
        return out
    }

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    // MARK: - JSON-RPC

    private func reply(_ id: Any?, _ result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": result]
    }

    private func error(_ id: Any?, code: Int, _ message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]]
    }
}

/// Something the caller asked for that cannot be done, said in words an agent can act on.
struct Complaint: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}
