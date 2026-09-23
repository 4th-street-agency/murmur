import Foundation
import os

/// What the app did, written down.
///
/// A bug that needs the app restarted is a bug you get one look at, and by the time it is
/// described the state that caused it is gone. This writes a line per event to a file that
/// outlives the process, so the next report comes with evidence instead of recollection.
///
/// Also to `os_log`, so Console shows it live while the file keeps the history.
public enum Log {
    /// One line per event, newest last.
    public nonisolated(unsafe) static var isEnabled = true

    private static let subsystem = "com.isaacwinters.murmur"
    private static let logger = os.Logger(subsystem: subsystem, category: "events")

    /// Serial, so lines cannot interleave, and off the caller's thread so logging never
    /// slows down the thing being logged.
    private static let queue = DispatchQueue(label: "\(subsystem).log", qos: .utility)

    public static var fileURL: URL {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/Murmur", isDirectory: true)
        return logs.appendingPathComponent("murmur.log")
    }

    /// Something happened. `detail` is for the values worth having later.
    public static func event(_ name: String, _ detail: [String: String] = [:]) {
        write(level: "  ", name: name, detail: detail)
        logger.info("\(line(name, detail), privacy: .public)")
    }

    /// Something failed. Same shape, louder.
    public static func failure(_ name: String, _ detail: [String: String] = [:]) {
        write(level: "！", name: name, detail: detail)
        logger.error("\(line(name, detail), privacy: .public)")
    }

    private static func line(_ name: String, _ detail: [String: String]) -> String {
        guard !detail.isEmpty else { return name }
        let pairs = detail.keys.sorted().map { "\($0)=\(detail[$0] ?? "")" }
        return name + " " + pairs.joined(separator: " ")
    }

    private static func write(level: String, name: String, detail: [String: String]) {
        guard isEnabled else { return }
        let stamp = Self.stamp.string(from: Date())
        let text = "\(stamp) \(level) \(line(name, detail))\n"
        queue.async {
            let url = fileURL
            let folder = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

            // Rolled rather than grown without limit: this runs for weeks at a time and a
            // log nobody can open is no better than no log.
            if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int,
               size > 2_000_000 {
                try? FileManager.default.removeItem(
                    at: url.deletingLastPathComponent().appendingPathComponent("murmur.previous.log"))
                try? FileManager.default.moveItem(
                    to: url.deletingLastPathComponent().appendingPathComponent("murmur.previous.log"),
                    from: url)
            }

            guard let data = text.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()
}

private extension FileManager {
    /// `moveItem(at:to:)` with the arguments the call site reads better in.
    func moveItem(to destination: URL, from source: URL) throws {
        try moveItem(at: source, to: destination)
    }
}
