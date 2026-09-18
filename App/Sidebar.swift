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

    /// Settings sits apart at the foot of the sidebar: it is where you go to change how the
    /// app behaves, not one of the things the app does.
    static var primary: [Pane] { [.dictation, .notetaker, .meetings, .dictionary, .snippets, .templates] }
}

struct Sidebar: View {
    @Binding var selection: Pane

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").font(.system(size: 15, weight: .semibold))
                Text("Murmur").font(.system(size: 17, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 14)

            ForEach(Pane.primary) { pane in
                SidebarRow(pane: pane, selection: $selection)
            }

            // A VStack rather than a List, because a List will not let a spacer push its
            // last item to the foot of the column.
            Spacer(minLength: 20)

            Divider().padding(.horizontal, 12).padding(.bottom, 8)
            SidebarRow(pane: .settings, selection: $selection)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .navigationSplitViewColumnWidth(min: 190, ideal: 212, max: 260)
    }
}

private struct SidebarRow: View {
    let pane: Pane
    @Binding var selection: Pane

    private var isSelected: Bool { selection == pane }

    var body: some View {
        Button {
            selection = pane
        } label: {
            HStack(spacing: 10) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 13))
                    .frame(width: 18)
                Text(pane.title).font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: Theme.rowRadius)
                    .fill(isSelected ? Theme.card : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
