import SwiftUI

/// The sections of the app.
enum Pane: String, CaseIterable, Identifiable {
    case dictation, notetaker, meetings, dictionary, snippets, templates, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dictation: "Dictation"
        case .notetaker: "Notetaker"
        case .meetings: "Meetings"
        case .dictionary: "Dictionary"
        case .snippets: "Snippets"
        case .templates: "Templates"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .dictation: "mic"
        case .notetaker: "record.circle"
        case .meetings: "calendar"
        case .dictionary: "character.book.closed"
        case .snippets: "scissors"
        case .templates: "doc.text"
        case .settings: "gearshape"
        }
    }

    /// Settings sits apart at the bottom, the way it does in most apps of this shape.
    static var primary: [Pane] { [.dictation, .notetaker, .meetings, .dictionary, .snippets, .templates] }
}

struct Sidebar: View {
    @Binding var selection: Pane

    var body: some View {
        List(selection: $selection) {
            Section {
                ForEach(Pane.primary) { pane in
                    Label(pane.title, systemImage: pane.symbol).tag(pane)
                }
            } header: {
                HStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Murmur")
                        .font(.system(size: 17, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .padding(.bottom, 8)
                .textCase(nil)
            }

            Spacer(minLength: 0)

            Section {
                Label(Pane.settings.title, systemImage: Pane.settings.symbol).tag(Pane.settings)
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
    }
}
