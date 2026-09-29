import Foundation

/// Commits what an agent changed, when the vault is a git repository.
///
/// Without this the history is only as good as whoever remembers to commit, which in a
/// folder being written to by agents is nobody. With it, every change an agent makes is a
/// diff with a message saying which tool made it, and `git revert` is the undo that the
/// Model Context Protocol does not have.
///
/// Does nothing at all when the vault is not a repository, so this is opt-in by the act of
/// running `git init` and never surprises anyone who has not.
struct VaultHistory {
    let vault: URL

    /// Whether the vault is a repository. Checked per call rather than cached: someone may
    /// run `git init` while an agent session is open, and the next write should land in it.
    var isTracked: Bool {
        (try? run(["rev-parse", "--is-inside-work-tree"])) != nil
    }

    /// Commits everything in the vault under a message naming what did it.
    ///
    /// Failure is swallowed on purpose. The note is already written, and a commit that
    /// could not be made is not a reason to tell an agent its work failed; it would retry
    /// and write the note twice.
    func record(_ what: String) {
        guard isTracked else { return }
        _ = try? run(["add", "-A"])
        // Nothing staged means nothing changed, and git treats that as an error. It is not
        // one here: two tools in a row can leave the tree identical.
        guard (try? run(["diff", "--cached", "--quiet"])) == nil else { return }
        _ = try? run(["commit", "-m", what])
    }

    @discardableResult
    private func run(_ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", vault.path] + arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Complaint("git \(arguments.first ?? "") exited \(process.terminationStatus)")
        }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
