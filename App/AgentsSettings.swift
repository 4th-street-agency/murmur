import AppKit
import MurmurMCP
import SwiftUI

/// Where Murmur's vault is offered to agents.
///
/// The server is a small executable that ships inside the app bundle, so there is nothing
/// to build and nothing to keep in step: it is updated whenever Murmur is. This screen
/// exists because the only hard part of connecting it is knowing the path, and that path
/// is inside a bundle nobody browses by hand.
struct AgentsSettings: View {
    @State private var copied: String?

    /// The server, beside the app's own binary.
    static var serverURL: URL? {
        let beside = Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS/murmur-mcp")
        return FileManager.default.isExecutableFile(atPath: beside.path) ? beside : nil
    }

    private var path: String { Self.serverURL?.path ?? "" }

    private var command: String { "claude mcp add murmur -- \"\(path)\"" }

    /// The URL form, for a platform that cannot spawn a process on this Mac.
    private var urlCommand: String {
        "\"\(path)\" --http --port 8787"
    }

    /// The token the HTTP endpoint requires. Read from where the server keeps it.
    private var token: String {
        (try? String(contentsOf: MCPToken.fileURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "(made on first run)"
    }

    private var urlConfiguration: String {
        """
        {
          "mcpServers": {
            "murmur": {
              "url": "http://127.0.0.1:8787/mcp",
              "headers": { "Authorization": "Bearer \(token)" }
            }
          }
        }
        """
    }

    /// What publishes the local endpoint at a public HTTPS address.
    ///
    /// The tunnel connects out from this Mac to 127.0.0.1 and publishes the far end, so
    /// nothing here ever listens on the network. That is why it is the shape to use rather
    /// than opening a port: there is no door to find, only one this Mac holds open.
    private var tunnelCommand: String {
        "cloudflared tunnel --url http://127.0.0.1:8787"
    }

    private var configuration: String {
        """
        {
          "mcpServers": {
            "murmur": {
              "command": "\(path)"
            }
          }
        }
        """
    }

    var body: some View {
        SettingsGroup(title: "Agents") {
            SettingsRow(
                title: "Murmur's notes, for your agents",
                detail: "A Model Context Protocol server over your vault. Agents can search, "
                    + "read, write and edit your notes, and make new ones. It reads the "
                    + "folder of Markdown files directly, so it works whether or not Murmur "
                    + "is open, and nothing leaves this Mac."
            ) {
                EmptyView()
            }

            if Self.serverURL == nil {
                SettingsRow(
                    title: "Not installed",
                    detail: "The server ships inside the app. This copy of Murmur was built "
                        + "without it: run scripts/install-mac.sh to get one that has it.",
                    showsDivider: false
                ) { EmptyView() }
            } else {
                SettingsRow(
                    title: "Claude Code",
                    detail: command
                ) {
                    copyButton(command, named: "command")
                }
                SettingsRow(
                    title: "Claude Desktop, and anything else that takes a config file",
                    detail: "Paste this into the app's MCP configuration."
                ) {
                    copyButton(configuration, named: "config")
                }
                SettingsRow(
                    title: "Over a URL, for platforms that cannot run a command",
                    detail: "Run this, then point the platform at "
                        + "http://127.0.0.1:8787/mcp. It listens on this Mac only, so "
                        + "reaching it from anywhere else means a tunnel you set up on "
                        + "purpose. Set MURMUR_MCP_TOKEN first and send it as a bearer "
                        + "token, which you want before any tunnel exists."
                ) {
                    HStack(spacing: 8) {
                        copyButton(urlCommand, named: "http")
                        copyButton(urlConfiguration, named: "urlconfig")
                    }
                }
                SettingsRow(
                    title: "Reachable from anywhere",
                    detail: "A hosted platform cannot reach 127.0.0.1 on this Mac; that "
                        + "address is its own. Run a tunnel and it publishes an https "
                        + "address that forwards here. Nothing on this Mac listens on the "
                        + "network either way. Anyone holding the address and the token "
                        + "can read, rewrite and delete every note, so treat the token the "
                        + "way you would a password."
                ) {
                    HStack(spacing: 8) {
                        copyButton(tunnelCommand, named: "tunnel")
                        copyButton(token, named: "token")
                    }
                }
                SettingsRow(
                    title: "The server itself",
                    detail: path,
                    showsDivider: false
                ) {
                    HStack(spacing: 8) {
                        copyButton(path, named: "path")
                        Button("Reveal") {
                            NSWorkspace.shared.activateFileViewerSelecting([Self.serverURL!])
                        }
                    }
                }
            }
        }
    }

    private func copyButton(_ text: String, named name: String) -> some View {
        Button(copied == name ? "Copied" : "Copy") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = name
            // Said, then forgotten. A button stuck on "Copied" stops meaning anything the
            // second time it is pressed.
            Task {
                try? await Task.sleep(for: .seconds(2))
                if copied == name { copied = nil }
            }
        }
    }
}
