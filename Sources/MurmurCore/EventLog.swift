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
    ///
    /// Off under tests. The log lives at a fixed path in the user's Library, so a test run
    /// writes into the same file the running app does: a suite that exercises failure paths
    /// put "take.save.failed error=disk full" into a real log, hundreds of lines in one
    /// millisecond, and buried the events an actual bug report needed.
    public nonisolated(unsafe) static var isEnabled = !isTesting

    /// Whether this process is a test bundle rather than the app.
    /// Measured rather than guessed. Under SwiftPM the process is `swiftpm-testing-helper`
    /// and the bundle path is inside the toolchain, so neither the process name alone nor a
    /// `.xctest` suffix on an argument is enough: the bundle is named on the command line
    /// as a path *containing* `.xctest`, ending in the executable inside it. Xcode sets the
    /// environment variable instead.
    static var isTesting: Bool {
        let info = ProcessInfo.processInfo
        if info.environment["XCTestConfigurationFilePath"] != nil { return true }
        if info.processName == "swiftpm-testing-helper" { return true }
        if info.processName.lowercased().contains("xctest") { return true }
        return info.arguments.contains { $0.contains(".xctest") }
    }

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

    /// Runs something that writes, and says so in the log when it fails.
    ///
    /// The shape `try?` has, without the silence. A swallowed write is a preference that
    /// does not stick or a template that quietly vanishes, and the first anyone hears of it
    /// is weeks later with nothing to look at. Returns nil on failure, so a caller that
    /// genuinely has nothing to do about it still reads as short as it did before.
    public static func attempt<T>(
        _ name: String, _ detail: [String: String] = [:], _ work: () throws -> T
    ) -> T? {
        do {
            return try work()
        } catch {
            failure(name, detail.merging(["error": error.localizedDescription]) { existing, _ in
                existing
            })
            return nil
        }
    }

    /// The same, for work that has to be awaited.
    ///
    /// `isolation` keeps the work in the caller's actor rather than hopping off it. Without
    /// it the compiler has to assume the closure crosses isolation, and every call site
    /// that touches a main-actor object is a data race it will not allow.
    @discardableResult
    public static func attempt<T>(
        _ name: String, _ detail: [String: String] = [:],
        isolation: isolated (any Actor)? = #isolation,
        _ work: () async throws -> sending T
    ) async -> sending T? {
        do {
            return try await work()
        } catch {
            failure(name, detail.merging(["error": error.localizedDescription]) { existing, _ in
                existing
            })
            return nil
        }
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
