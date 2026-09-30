#if os(macOS)
import Foundation
import MurmurCore
import Testing
@testable import Vault

@discardableResult
private func git(_ arguments: [String], in directory: URL) -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = ["-C", directory.path] + arguments
    let out = Pipe()
    process.standardOutput = out
    process.standardError = Pipe()
    try? process.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(data: data, encoding: .utf8) ?? ""
}

/// A vault with a bare repository standing in for the remote, so a push is a real push.
private func withARemote(_ body: (VaultGit, URL, URL) throws -> Void) throws {
    let base = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("murmur-sync-\(UUID().uuidString)", isDirectory: true)
    let vault = base.appendingPathComponent("vault")
    let remote = base.appendingPathComponent("remote.git")
    try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }

    git(["init", "-q", "--bare", "-b", "main"], in: remote)
    git(["init", "-q", "-b", "main"], in: vault)
    git(["config", "user.email", "test@example.com"], in: vault)
    git(["config", "user.name", "A Test"], in: vault)
    git(["remote", "add", "origin", remote.path], in: vault)
    try "first".write(to: vault.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
    git(["add", "-A"], in: vault)
    git(["commit", "-q", "-m", "first"], in: vault)
    git(["push", "-q", "-u", "origin", "main"], in: vault)

    try body(VaultGit(root: vault), vault, remote)
}

@Test func aVaultWithARemoteIsConnected() throws {
    try withARemote { sync, _, _ in #expect(sync.isConnected) }
}

@Test func aVaultWithNoRepositoryIsNot() throws {
    let plain = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("murmur-plain-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: plain) }
    #expect(!VaultGit(root: plain).isConnected)
}

@Test func aRepositoryWithNoRemoteIsNotConnected() throws {
    // Nothing to push to, so pushing must not be attempted and must not look like failure.
    let alone = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("murmur-alone-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: alone, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: alone) }
    git(["init", "-q", "-b", "main"], in: alone)
    #expect(!VaultGit(root: alone).isConnected)
    #expect(!VaultGit(root: alone).push("nothing to push to"))
}

@Test func aChangedNoteReachesTheRemote() throws {
    try withARemote { sync, vault, remote in
        try "a new note".write(
            to: vault.appendingPathComponent("b.md"), atomically: true, encoding: .utf8)
        #expect(sync.push("note.save"))
        // Read back out of the remote rather than out of the working copy.
        #expect(git(["show", "main:b.md"], in: remote).contains("a new note"))
    }
}

@Test func nothingChangedMeansNothingIsPushed() throws {
    // An autosave that rewrote a note identically is the ordinary case, and git calls an
    // empty commit an error.
    try withARemote { sync, _, _ in
        #expect(!sync.push("nothing changed"))
    }
}

@Test func theCommitMessageIsCarried() throws {
    try withARemote { sync, vault, remote in
        try "x".write(to: vault.appendingPathComponent("c.md"), atomically: true, encoding: .utf8)
        sync.push("note.save: Kickoff")
        #expect(git(["log", "-1", "--format=%s", "main"], in: remote).contains("note.save: Kickoff"))
    }
}

@Test func whatWasWrittenElsewhereComesBack() throws {
    try withARemote { sync, vault, remote in
        // Another clone pushes something, the way the cloud endpoint would.
        let other = vault.deletingLastPathComponent().appendingPathComponent("other")
        git(["clone", "-q", remote.path, other.path], in: vault.deletingLastPathComponent())
        git(["config", "user.email", "other@example.com"], in: other)
        git(["config", "user.name", "Someone Else"], in: other)
        try "from the cloud".write(
            to: other.appendingPathComponent("cloud.md"), atomically: true, encoding: .utf8)
        git(["add", "-A"], in: other)
        git(["commit", "-q", "-m", "from the cloud"], in: other)
        git(["push", "-q"], in: other)

        #expect(sync.pull())
        let arrived = vault.appendingPathComponent("cloud.md")
        #expect(FileManager.default.fileExists(atPath: arrived.path))
    }
}

@Test func pullingWithLocalWorkUncommittedDoesNotWedge() throws {
    // A rebase refuses to start on a dirty tree, and every pull from then on fails for a
    // reason that has nothing to do with the remote.
    try withARemote { sync, vault, remote in
        let other = vault.deletingLastPathComponent().appendingPathComponent("other2")
        git(["clone", "-q", remote.path, other.path], in: vault.deletingLastPathComponent())
        git(["config", "user.email", "other@example.com"], in: other)
        git(["config", "user.name", "Someone Else"], in: other)
        try "theirs".write(
            to: other.appendingPathComponent("theirs.md"), atomically: true, encoding: .utf8)
        git(["add", "-A"], in: other)
        git(["commit", "-q", "-m", "theirs"], in: other)
        git(["push", "-q"], in: other)

        // Meanwhile, unsaved work here.
        try "mine".write(
            to: vault.appendingPathComponent("mine.md"), atomically: true, encoding: .utf8)

        #expect(sync.pull())
        #expect(FileManager.default.fileExists(atPath: vault.appendingPathComponent("theirs.md").path))
        // And the local note survived being pulled around.
        let mine = try String(contentsOf: vault.appendingPathComponent("mine.md"), encoding: .utf8)
        #expect(mine == "mine")
    }
}

@Test func pullingWhenThereIsNothingNewSaysSo() throws {
    try withARemote { sync, _, _ in
        #expect(!sync.pull())
    }
}
#endif
