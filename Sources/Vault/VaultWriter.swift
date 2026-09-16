import Foundation
import MurmurCore

public struct VaultWriter: Sendable {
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
