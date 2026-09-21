import SwiftUI

@main
struct MurmurPhoneApp: App {
    @StateObject private var vault = VaultLocation()
    @StateObject private var model = PhoneNotesModel()

    var body: some Scene {
        WindowGroup {
            NotesScreen(vault: vault, model: model)
                .onAppear {
                    model.root = vault.root
                    model.prepareModel()
                }
                .onChange(of: vault.root) { _, new in model.root = new }
        }
    }
}
