import Foundation
import MurmurCore
import Testing
import Vault
@testable import MurmurMCP

/// A vault in a temporary folder, with whatever notes a test needs in it.
private func inAVault(
    _ notes: [(title: String, body: String, folder: String?, tags: [String])] = [],
    _ body: (MurmurMCPServer, URL) async throws -> Void
) async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("murmur-mcp-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let writer = NoteWriter(root: root)
    for (index, wanted) in notes.enumerated() {
        var note = Note()
        note.title = wanted.title
        note.thoughts = wanted.body
        note.folder = wanted.folder
        note.tags = wanted.tags
        note.startedAt = Date().addingTimeInterval(TimeInterval(-60 * index))
        _ = try await writer.save(note)
    }
    try await body(MurmurMCPServer(vault: root), root)
}

private func request(_ method: String, _ params: [String: Any]? = nil, id: Int = 1) -> [String: Any] {
    var message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
    if let params { message["params"] = params }
    return message
}

private func call(_ name: String, _ arguments: [String: Any] = [:]) -> [String: Any] {
    request("tools/call", ["name": name, "arguments": arguments])
}

/// The text a tool answered with.
private func text(_ reply: [String: Any]?) -> String {
    let result = reply?["result"] as? [String: Any] ?? [:]
    let content = result["content"] as? [[String: Any]] ?? []
    return content.compactMap { $0["text"] as? String }.joined(separator: "\n")
}

private func isError(_ reply: [String: Any]?) -> Bool {
    (reply?["result"] as? [String: Any])?["isError"] as? Bool == true
}

// MARK: - The handshake

@Test func itIntroducesItself() async throws {
    try await inAVault { server, _ in
        let reply = await server.handle(request("initialize"))
        let result = reply?["result"] as? [String: Any]
        #expect(result?["protocolVersion"] as? String == MurmurMCPServer.protocolVersion)
        #expect((result?["serverInfo"] as? [String: Any])?["name"] as? String == "murmur")
        // Tools have to be declared or a client never asks for them.
        #expect((result?["capabilities"] as? [String: Any])?["tools"] != nil)
    }
}

@Test func aNotificationGetsNoReply() async throws {
    // A message with no id must not be answered. Some clients report it; others hang.
    try await inAVault { server, _ in
        var message = request("notifications/initialized")
        message.removeValue(forKey: "id")
        #expect(await server.handle(message) == nil)
    }
}

@Test func anUnknownMethodIsAnError() async throws {
    try await inAVault { server, _ in
        let reply = await server.handle(request("does/notExist"))
        #expect((reply?["error"] as? [String: Any])?["code"] as? Int == -32601)
    }
}

@Test func everyToolIsListedWithASchema() async throws {
    try await inAVault { server, _ in
        let reply = await server.handle(request("tools/list"))
        let tools = (reply?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        #expect(tools.count == MurmurMCPServer.Tool.all.count)
        for tool in tools {
            #expect((tool["name"] as? String)?.isEmpty == false)
            #expect((tool["description"] as? String)?.isEmpty == false)
            let schema = tool["inputSchema"] as? [String: Any]
            #expect(schema?["type"] as? String == "object")
            #expect(schema?["properties"] != nil, "\(tool["name"] ?? "?") has no properties")
        }
    }
}

@Test func everyRequiredArgumentIsOneTheToolDeclares() async throws {
    // A required name that is not in the properties is a schema a client cannot satisfy.
    for tool in MurmurMCPServer.Tool.all {
        for name in tool.required {
            #expect(tool.properties[name] != nil, "\(tool.name) requires an undeclared \(name)")
        }
    }
}

// MARK: - Reading

@Test func notesAreListedNewestFirst() async throws {
    try await inAVault([
        ("Newest", "a", nil, []), ("Middle", "b", nil, []), ("Oldest", "c", nil, []),
    ]) { server, _ in
        let answer = text(await server.handle(call("list_notes")))
        let newest = answer.range(of: "Newest")!.lowerBound
        let oldest = answer.range(of: "Oldest")!.lowerBound
        #expect(newest < oldest)
    }
}

@Test func aFolderNarrowsTheList() async throws {
    try await inAVault([
        ("In a folder", "a", "Clients", []), ("Loose", "b", nil, []),
    ]) { server, _ in
        let answer = text(await server.handle(call("list_notes", ["folder": "Clients"])))
        #expect(answer.contains("In a folder"))
        #expect(!answer.contains("Loose"))
    }
}

@Test func searchFindsWordsInTheBody() async throws {
    try await inAVault([("Kickoff", "the warranty covers ten years", nil, [])]) { server, _ in
        #expect(text(await server.handle(call("search_notes", ["query": "warranty"])))
            .contains("Kickoff"))
    }
}

@Test func searchFindsATag() async throws {
    try await inAVault([("Tagged", "body", nil, ["acme"]), ("Plain", "body", nil, [])]) { server, _ in
        let answer = text(await server.handle(call("search_notes", ["query": "#acme"])))
        #expect(answer.contains("Tagged"))
        #expect(!answer.contains("Plain"))
    }
}

@Test func searchSaysSoWhenNothingMatches() async throws {
    try await inAVault([("Kickoff", "body", nil, [])]) { server, _ in
        // An empty answer an agent cannot tell from a broken tool is worse than a sentence.
        #expect(!text(await server.handle(call("search_notes", ["query": "zzzz"]))).isEmpty)
    }
}

@Test func aSearchResultCarriesThePathThatReadsItBack() async throws {
    // The two tools have to fit together: what search returns is what read takes.
    try await inAVault([("Kickoff", "the body of it", nil, [])]) { server, _ in
        let listing = text(await server.handle(call("search_notes", ["query": "Kickoff"])))
        let path = listing.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasSuffix(".md") }
        let whole = text(await server.handle(call("read_note", ["path": try #require(path)])))
        #expect(whole.contains("the body of it"))
    }
}

@Test func readingANoteThatIsNotThereSaysSoRatherThanFailingSilently() async throws {
    try await inAVault { server, _ in
        let reply = await server.handle(call("read_note", ["path": "/nowhere/at/all.md"]))
        #expect(isError(reply))
        #expect(text(reply).contains("/nowhere/at/all.md"))
    }
}

@Test func theFoldersAreListed() async throws {
    try await inAVault([("One", "a", "Clients", []), ("Two", "b", "Admin", [])]) { server, _ in
        let answer = text(await server.handle(call("list_folders")))
        #expect(answer.contains("Clients"))
        #expect(answer.contains("Admin"))
    }
}

// MARK: - Writing

@Test func aNoteCanBeCreated() async throws {
    try await inAVault { server, root in
        let reply = await server.handle(call("create_note", [
            "title": "From an agent", "body": "written elsewhere", "tags": ["acme"],
        ]))
        #expect(!isError(reply))
        let notes = await NoteWriter(root: root).list()
        #expect(notes.map(\.title) == ["From an agent"])
        #expect(notes.first?.tags == ["acme"])
        #expect(notes.first?.thoughts.contains("written elsewhere") == true)
    }
}

@Test func creatingANoteNeverTouchesOneThatIsAlreadyThere() async throws {
    // The one write this offers is additive. An agent must not be able to lose a note.
    try await inAVault([("Existing", "do not lose me", nil, [])]) { server, root in
        _ = await server.handle(call("create_note", ["title": "Existing", "body": "different"]))
        let notes = await NoteWriter(root: root).list()
        #expect(notes.count == 2)
        #expect(notes.contains { $0.thoughts.contains("do not lose me") })
    }
}

@Test func aNoteWithoutATitleIsRefused() async throws {
    try await inAVault { server, root in
        #expect(isError(await server.handle(call("create_note", ["body": "orphan"]))))
        #expect(await NoteWriter(root: root).list().isEmpty)
    }
}

@Test func thereIsNoWayToDeleteOrOverwriteThroughThisServer() async throws {
    // Stated as a test so adding one later is a deliberate act rather than a slip.
    let names = MurmurMCPServer.Tool.all.map(\.name)
    #expect(!names.contains { $0.contains("delete") || $0.contains("remove") })
    #expect(!names.contains { $0.contains("update") || $0.contains("overwrite") })
}

@Test func anUnknownToolIsAnError() async throws {
    try await inAVault { server, _ in
        let reply = await server.handle(call("do_something_else"))
        #expect((reply?["error"] as? [String: Any])?["code"] as? Int == -32602)
    }
}
