import AppKit
import MurmurMCP
import SwiftUI

/// Where Murmur's notes are handed to agents.
///
/// One thing to copy. Everything else this screen could say — a command, a config file, a
/// path inside a bundle, a token to fetch from somewhere else — is a step between wanting
/// an agent to read your notes and having one, and every step is somewhere to get stuck.
struct AgentsSettings: View {
    @ObservedObject var settings: AppSettings
    @State private var copied = false

    /// The one string: the endpoint with the token already in it.
    ///
    /// The token belongs in a header, and the header is still accepted. It is offered in
    /// the URL because a platform that will only take a URL is otherwise no use at all,
    /// and a token in a URL beats no token. It does mean the secret travels in anything
    /// that logs a URL, which is why the line below says so rather than leaving it to be
    /// discovered.
    private var connectURL: String? {
        guard let endpoint = settings.document.mcpEndpoint, !endpoint.isEmpty,
              let token = settings.document.mcpToken, !token.isEmpty
        else { return nil }
        return "\(endpoint)?token=\(token)"
    }

    private var isSyncing: Bool { settings.document.syncsVaultWithGit ?? true }

    var body: some View {
        SettingsGroup(title: "Agents") {
            if let connectURL {
                SettingsRow(
                    title: "Give an agent this URL",
                    detail: "It can search, read, write and edit your notes through it. "
                        + "Anyone holding this URL can too, so treat it the way you would a "
                        + "password: it carries the token, so it ends up in anything that "
                        + "logs a web address."
                ) {
                    Button(copied ? "Copied" : "Copy URL") { copy(connectURL) }
                        .buttonStyle(PrimaryPill())
                        .fixedSize()
                }
                SettingsRow(
                    title: "Notes reach it by syncing your vault",
                    detail: syncDetail,
                    showsDivider: false
                ) {
                    Toggle("", isOn: Binding(
                        get: { isSyncing },
                        set: { settings.document.syncsVaultWithGit = $0 }
                    ))
                    .labelsHidden()
                }
            } else {
                SettingsRow(
                    title: "No agent endpoint yet",
                    detail: "Murmur can serve your notes to agents over the Model Context "
                        + "Protocol. Setting that up is a one-time job; see docs/mcp.md in "
                        + "the project. Once it is running, put its address and token in "
                        + "the settings file and this becomes one URL to copy.",
                    showsDivider: false
                ) {
                    Button("Open settings file") {
                        NSWorkspace.shared.activateFileViewerSelecting([settings.settingsFileURL])
                    }
                }
            }
        }
    }

    private var syncDetail: String {
        let git = VaultGitStatus(root: settings.vaultRoot)
        guard git.isConnected else {
            return "Your vault is not connected to a remote, so nothing is being sent or "
                + "fetched. Notes written here stay here."
        }
        return "Notes are pushed a few seconds after you stop typing, and anything an agent "
            + "wrote is fetched every couple of minutes."
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        // Said, then forgotten. A button stuck on "Copied" stops meaning anything the
        // second time it is pressed.
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

/// Whether the vault has somewhere to sync to, asked without importing the whole of Vault
/// into this file's dependencies.
private struct VaultGitStatus {
    let root: URL

    var isConnected: Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root.path, "remote"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return false }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return false }
        return !(String(data: data, encoding: .utf8) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
