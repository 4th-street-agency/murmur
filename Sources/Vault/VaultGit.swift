// Running git means running a program, and the phone cannot run one. The whole file is
// behind this rather than each call, because a `VaultGit` that answered "not connected" on
// iOS would read like a vault with no remote instead of a platform that cannot ask.
#if os(macOS)
import Foundation
import MurmurCore

/// Keeps the vault in step with its git remote.
///
/// The vault is a folder of Markdown files, and once it is a repository with a remote it
/// is also the way notes reach a cloud agent endpoint and the way that endpoint's edits
/// come back. Without this the two halves drift and somebody has to remember to push,
/// which nobody does.
///
/// Every operation is best-effort and says so in the log. A note is already written to
/// disk before any of this runs, so a failure to sync is never a reason to tell the user
/// their note did not save.
public struct VaultGit: Sendable {
    public let root: URL

    public init(root: URL) { self.root = root }

    /// Whether the vault is a repository with somewhere to push to.
    public var isConnected: Bool {
        guard run(["rev-parse", "--is-inside-work-tree"]) != nil else { return false }
        return run(["remote"])?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    /// Commits whatever has changed and pushes it.
    ///
    /// Returns false when there was nothing to do or it could not be done, which the
    /// caller treats the same way: quietly.
    @discardableResult
    public func push(_ message: String) -> Bool {
        guard isConnected else { return false }
        _ = run(["add", "-A"])
        // Nothing staged means nothing changed, and git calls that an error. It is not one
        // here: an autosave that rewrote a note identically is the ordinary case.
        guard run(["diff", "--cached", "--quiet"]) == nil else { return false }
        guard run(["commit", "-m", message]) != nil else {
            Log.failure("vault.commit.failed", ["message": message])
            return false
        }
        guard run(["push"]) != nil else {
            // Worth saying out loud: the note is committed locally and will go up with the
            // next push, but until then the cloud does not have it.
            Log.failure("vault.push.failed", ["message": message])
            return false
        }
        Log.event("vault.push", ["message": message])
        return true
    }

    /// Brings down what was changed elsewhere.
    ///
    /// Rebasing rather than merging, so a vault edited in two places reads as one history
    /// rather than a thicket of merge commits nobody will ever look at.
    @discardableResult
    public func pull() -> Bool {
        guard isConnected else { return false }
        // Local work is committed first, or a rebase refuses to start and every pull from
        // then on fails for a reason that has nothing to do with the remote.
        _ = run(["add", "-A"])
        if run(["diff", "--cached", "--quiet"]) == nil {
            _ = run(["commit", "-m", "Notes written on this Mac"])
        }
        guard let output = run(["pull", "--rebase", "--autostash"]) else {
            Log.failure("vault.pull.failed")
            return false
        }
        let changed = !output.contains("Already up to date")
        if changed { Log.event("vault.pull", ["changed": "true"]) }
        return changed
    }

    /// Runs git, returning its output, or nil when it failed.
    private func run(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root.path] + arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
#endif
