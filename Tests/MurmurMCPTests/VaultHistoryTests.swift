import Foundation
import MurmurCore
import Testing
import Vault
@testable import MurmurMCP

@discardableResult
private func git(_ arguments: [String], in vault: URL) -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = ["-C", vault.path] + arguments
    let out = Pipe()
    process.standardOutput = out
    process.standardError = Pipe()
    try? process.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(data: data, encoding: .utf8) ?? ""
}

/// A vault that is, or is not, a repository.
private func inAVault(
    tracked: Bool, _ body: (MurmurMCPServer, URL) async throws -> Void
) async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("murmur-history-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    if tracked {
        git(["init", "-q", "-b", "main"], in: root)
        git(["config", "user.email", "test@example.com"], in: root)
        git(["config", "user.name", "A Test"], in: root)
        git(["commit", "-q", "--allow-empty", "-m", "empty"], in: root)
    }
    try await body(MurmurMCPServer(vault: root), root)
}

private func call(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
    ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
     "params": ["name": name, "arguments": arguments]]
}

private func commits(in vault: URL) -> [String] {
    git(["log", "--format=%s"], in: vault)
        .split(separator: "\n").map(String.init)
}

@Test func writingANoteLeavesACommitBehind() async throws {
    try await inAVault(tracked: true) { server, root in
        _ = await server.handle(call("create_note", ["title": "From an agent", "body": "words"]))
        let messages = commits(in: root)
        #expect(messages.first?.contains("create_note") == true)
        #expect(messages.first?.contains("From an agent") == true)
    }
}

@Test func theCommitSaysWhichToolMadeTheChange() async throws {
    try await inAVault(tracked: true) { server, root in
        _ = await server.handle(call("create_note", ["title": "Kickoff", "body": "first"]))
        let path = try #require(await NoteWriter(root: root).list().first?.fileURL?.path)
        _ = await server.handle(call("append_to_note", ["path": path, "text": "second"]))
        #expect(commits(in: root).first?.contains("append_to_note") == true)
    }
}

@Test func aDeletedNoteIsRecoverableFromTheHistory() async throws {
    // The point of all of it: an agent removing a note leaves something to revert.
    try await inAVault(tracked: true) { server, root in
        _ = await server.handle(call("create_note", ["title": "Doomed", "body": "keep me"]))
        let path = try #require(await NoteWriter(root: root).list().first?.fileURL?.path)
        _ = await server.handle(call("delete_note", ["path": path]))

        #expect(await NoteWriter(root: root).list().isEmpty)
        #expect(commits(in: root).first?.contains("delete_note") == true)
        // The note's text is still in the history even though the note is not in the list.
        // Built from the last two components rather than by trimming a prefix: a temporary
        // folder under /var is really under /private/var, and trimming one spelling off the
        // other leaves a path that is neither.
        let file = URL(fileURLWithPath: path)
        let relative = file.deletingLastPathComponent().lastPathComponent
            + "/" + file.lastPathComponent
        let previous = git(["show", "HEAD~1:" + relative], in: root)
        #expect(previous.contains("keep me"), "looked for \(relative)")
    }
}

@Test func readingChangesNothingSoItCommitsNothing() async throws {
    try await inAVault(tracked: true) { server, root in
        let before = commits(in: root).count
        _ = await server.handle(call("search_notes", ["query": "anything"]))
        _ = await server.handle(call("list_folders", [:]))
        #expect(commits(in: root).count == before)
    }
}

@Test func aVaultThatIsNotARepositoryIsLeftAlone() async throws {
    // Opting in is the act of running git init. Nothing here creates a repository.
    try await inAVault(tracked: false) { server, root in
        _ = await server.handle(call("create_note", ["title": "Kickoff", "body": "words"]))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path))
        // And the note was still written: git being absent is not a failure.
        #expect(await NoteWriter(root: root).list().count == 1)
    }
}

@Test func aFailedCommitDoesNotFailTheWrite() async throws {
    // A repository with no identity configured cannot commit. The note still has to land,
    // or an agent retries and writes it twice.
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("murmur-history-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    git(["init", "-q", "-b", "main"], in: root)
    git(["config", "user.email", ""], in: root)
    git(["config", "user.name", ""], in: root)

    let server = MurmurMCPServer(vault: root)
    _ = await server.handle(call("create_note", ["title": "Kickoff", "body": "words"]))
    #expect(await NoteWriter(root: root).list().count == 1)
}
