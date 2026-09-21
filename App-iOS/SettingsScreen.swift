import SwiftUI
import UniformTypeIdentifiers

/// Three things: where the notes go, and two facts about how the app works.
struct SettingsScreen: View {
    @ObservedObject var vault: VaultLocation
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let name = vault.externalName {
                        Label(name, systemImage: "folder.badge.person.crop")
                        Button("Use Murmur's own folder instead") { vault.useContainer() }
                    } else {
                        Label("Inside Murmur", systemImage: "folder")
                        Text("Reachable in Files under Murmur, but not synced anywhere.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button("Choose a folder\u{2026}") { picking = true }
                } header: {
                    Text("Where notes are saved")
                } footer: {
                    Text("Point this at the same synced folder your Mac uses, in iCloud Drive or wherever you keep it, and notes made here show up there. Murmur has no account and no server.")
                }

                if let problem = vault.problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                    }
                }

                Section("What stays on this iPhone") {
                    Text("Recording, transcription and summaries all run on the device. Nothing is uploaded.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { vault.choose(url) }
            }
        }
    }
}
