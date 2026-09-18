import SwiftUI

/// The app's one window: a sidebar of sections, and the selected section beside it.
struct MainWindow: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var delegate: AppDelegate
    @State private var selection: Pane = .dictation
    @StateObject private var notetaker = NotetakerModel()
    @State private var showingSetup = false

    var body: some View {
        content.onAppear { showingSetup = !settings.document.hasCompletedSetup }
    }

    private var content: some View {
        NavigationSplitView {
            Sidebar(selection: $selection)
        } detail: {
            switch selection {
            case .dictation: DictationPane(settings: settings, delegate: delegate)
            case .notetaker: NotetakerPane(settings: settings, model: notetaker)
            case .meetings: MeetingsPane(notetaker: notetaker) { selection = .notetaker }
            case .dictionary: DictionaryPane(settings: settings)
            case .snippets: SnippetsPane(settings: settings)
            case .settings: SettingsPane(settings: settings)
            }
        }
        .background(Theme.canvas)
        .frame(minWidth: 980, minHeight: 620)
        .sheet(isPresented: $showingSetup) {
            OnboardingSheet(settings: settings) { showingSetup = false }
        }
    }
}
