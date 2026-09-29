import Foundation

/// The secret that stands between the internet and every note in the vault.
///
/// Generated once and kept beside the settings, so exposing the server takes no setup and
/// is never accidentally unprotected. There is no mode without one: this endpoint can
/// read, rewrite and delete every note, and a public URL without a token is a stranger's
/// write access to your work.
public enum MCPToken {
    public static var fileURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Murmur/mcp-token")
    }

    /// The token, made and saved the first time it is asked for.
    ///
    /// `MURMUR_MCP_TOKEN` wins when set, so a token can be supplied by whatever already
    /// manages secrets without this writing one to disk at all.
    public static func resolve() -> String {
        if let given = ProcessInfo.processInfo.environment["MURMUR_MCP_TOKEN"], !given.isEmpty {
            return given
        }
        if let stored = try? String(contentsOf: fileURL, encoding: .utf8) {
            let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        let made = generate()
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? made.write(to: fileURL, atomically: true, encoding: .utf8)
        // Readable by this user and nobody else, which is the point of it.
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        return made
    }

    /// 32 bytes from the system's random source, in hex.
    static func generate() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    /// Compares without leaking how much of the token was right.
    ///
    /// A plain `==` stops at the first wrong byte, and the time that takes is enough to
    /// find a secret one byte at a time over enough requests. On a public URL that is a
    /// real attack rather than a theoretical one.
    public static func matches(_ given: String?, _ expected: String) -> Bool {
        guard let given else { return false }
        let a = Array(given.utf8)
        let b = Array(expected.utf8)
        // The length itself is not secret, but the comparison must still run to the end.
        var difference = a.count == b.count ? 0 : 1
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            difference |= Int(left ^ right)
        }
        return difference == 0
    }
}
