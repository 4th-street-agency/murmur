import SwiftUI

/// The app's one window: a sidebar of sections, and the selected section beside it.
struct MainWindow: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var delegate: AppDelegate
    @State private var selection: Pane = .dictation

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection)
        } detail: {
            switch selection {
            case .dictation: DictationPane(settings: settings, delegate: delegate)
            case .notetaker: NotetakerPane(settings: settings)
            case .dictionary: DictionaryPane(settings: settings)
            case .snippets: SnippetsPane(settings: settings)
            case .settings: SettingsPane(settings: settings)
            }
        }
        .frame(minWidth: 900, minHeight: 560)
    }
}
