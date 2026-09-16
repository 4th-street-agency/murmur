import Foundation
import MurmurCore

/// Writes dictation takes into the vault.
///
/// An actor, not a struct. `append` checks whether the file exists and then writes,
/// and those two steps must not interleave: two concurrent appends can both see "no
/// file", both take the create path, and the second `.atomic` write then replaces the
/// first entry and its header outright. That is silent data loss, not an error.
/// Today's only caller is main-actor serialised, but the meeting notes in a later plan
/// write into this same vault, so the serialisation belongs here rather than in a
/// convention callers have to remember.
public actor VaultWriter {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public func append(_ take: DictationTake) throws {
        let relative = VaultLocator.dictationLogPath(for: take.startedAt)
        let file = root.appendingPathComponent(relative)
        let directory = file.deletingLastPathComponent()

        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true
            )
        } catch {
            throw MurmurError.vaultUnavailable(reason: error.localizedDescription)
        }

        let isNew = !FileManager.default.fileExists(atPath: file.path)
        let text = (isNew ? DictationLogFormatter.header(for: take.startedAt) : "")
            + DictationLogFormatter.entry(for: take)

        guard let data = text.data(using: .utf8) else {
            throw MurmurError.vaultUnavailable(reason: "could not encode the entry")
        }

        do {
            if isNew {
                try data.write(to: file, options: .atomic)
            } else {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            }
        } catch {
            throw MurmurError.vaultUnavailable(reason: error.localizedDescription)
        }
    }
}
