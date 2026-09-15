import SwiftUI

@main
struct MurmurApp: App {
    var body: some Scene {
        MenuBarExtra("Murmur", systemImage: "waveform") {
            Text("Murmur 0.1.0")
            Divider()
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
