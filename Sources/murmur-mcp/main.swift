import Foundation
import MurmurMCP
import Vault

// Murmur's vault over stdio, for agents.
//
// Newline-delimited JSON-RPC, which is what the Model Context Protocol's stdio transport
// is. Nothing is printed to stdout that is not a message: a stray line of logging there
// is indistinguishable from a malformed reply and takes the connection down. Anything
// worth saying goes to stderr, which clients show in their logs.

/// Where the notes are.
///
/// The app's own settings first, so this points at the same folder Murmur is writing to
/// without anyone having to say where that is twice. `MURMUR_VAULT` overrides it, which is
/// how a second vault is read without touching the app's settings.
let vault: URL = {
    if let given = ProcessInfo.processInfo.environment["MURMUR_VAULT"], !given.isEmpty {
        return URL(fileURLWithPath: (given as NSString).expandingTildeInPath)
    }
    let settings = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Murmur/settings.json")
    if let data = try? Data(contentsOf: settings),
       let document = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
       let stored = document["vaultRoot"] as? String,
       let url = URL(string: stored), url.isFileURL {
        return url
    }
    return FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Documents/Murmur")
}()

FileHandle.standardError.write(Data("murmur-mcp reading \(vault.path)\n".utf8))

let server = MurmurMCPServer(vault: vault)
let out = FileHandle.standardOutput

while let line = readLine(strippingNewline: true) {
    guard !line.isEmpty, let data = line.data(using: .utf8) else { continue }
    guard let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
        FileHandle.standardError.write(Data("could not read a message\n".utf8))
        continue
    }
    guard let reply = await server.handle(message) else { continue }
    guard let encoded = try? JSONSerialization.data(withJSONObject: reply) else { continue }
    out.write(encoded)
    out.write(Data("\n".utf8))
}
