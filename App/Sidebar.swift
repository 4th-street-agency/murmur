import SwiftUI

/// The sections of the app.
enum Pane: String, CaseIterable, Identifiable {
    case notetaker, dictation, dictionary, snippets, meetings, templates, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notetaker: "Notetaker"
        case .dictation: "Dictation"
        case .dictionary: "Dictionary"
        case .snippets: "Snippets"
        case .meetings: "Meetings"
        case .templates: "Templates"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .notetaker: "record.circle"
        case .dictation: "mic"
        case .dictionary: "character.book.closed"
        case .snippets: "scissors"
        case .meetings: "calendar"
        case .templates: "doc.text"
        case .settings: "gearshape"
        }
    }

    /// The pages that live under Dictation. Both shape how dictation comes out, so they
    /// belong to it rather than standing beside it as peers.
    static let dictationChildren: [Pane] = [.dictionary, .snippets]
}

struct Sidebar: View {
    @Binding var selection: Pane
    /// Opens on its own when a child is showing, so arriving from anywhere else does not
    /// leave the selected page hidden inside a collapsed group.
    @State private var dictationExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").font(.system(size: 15, weight: .semibold))
                Text("Murmur").font(.system(size: 17, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 14)

            SidebarRow(pane: .notetaker, selection: $selection)

            SidebarRow(
                pane: .dictation,
                selection: $selection,
                isExpanded: dictationExpanded,
                toggleExpanded: { dictationExpanded.toggle() }
            )
            if dictationExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Pane.dictationChildren) { child in
                        SidebarRow(pane: child, selection: $selection, isChild: true)
                    }
                }
                // A rule down the left, the way a quotation is marked: these pages are
                // said by Dictation rather than standing beside it.
                //
                // An overlay rather than a sibling in an HStack. A bare Rectangle has no
                // height of its own, so beside the rows it grew to every point the sidebar
                // would give it and pushed the rest of the list to the floor. As an
                // overlay it can only be as tall as what it marks.
                .overlay(alignment: .leading) {
                    Rectangle().fill(Theme.hairline).frame(width: 1)
                }
                .padding(.leading, 19)
                .transition(.opacity)
            }

            SidebarRow(pane: .meetings, selection: $selection)
            SidebarRow(pane: .templates, selection: $selection)

            // A VStack rather than a List, because a List will not let a spacer push its
            // last item to the foot of the column.
            Spacer(minLength: 20)

            Divider().padding(.horizontal, 12).padding(.bottom, 8)
            SidebarRow(pane: .settings, selection: $selection)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.easeOut(duration: 0.16), value: dictationExpanded)
        .onAppear { dictationExpanded = Pane.dictationChildren.contains(selection) }
        .onChange(of: selection) { _, new in
            if Pane.dictationChildren.contains(new) { dictationExpanded = true }
        }
        // The floor comes down with the window's: a sidebar that refuses to shrink is
        // what stops a split view narrowing at all.
        .navigationSplitViewColumnWidth(min: 150, ideal: 212, max: 260)
    }
}

private struct SidebarRow: View {
    let pane: Pane
    @Binding var selection: Pane
    var isChild = false
    var isExpanded: Bool?
    var toggleExpanded: (() -> Void)?

    @State private var isHovering = false

    private var isSelected: Bool { selection == pane }

    /// Secondary at rest, full strength on hover or when selected, so the sidebar answers
    /// the pointer before it is clicked.
    private var foreground: Color {
        isSelected || isHovering ? .primary : .secondary
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                selection = pane
            } label: {
                HStack(spacing: 10) {
                    if !isChild {
                        Image(systemName: pane.symbol).font(.system(size: 13)).frame(width: 18)
                    }
                    Text(pane.title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(foreground)
                .padding(.leading, isChild ? 12 : 10)
                .padding(.trailing, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: Theme.rowRadius)
                        .fill(isSelected ? Theme.card : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let isExpanded, let toggleExpanded {
                Button(action: toggleExpanded) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(isHovering ? Color.primary : Color.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "Hide dictionary and snippets" : "Show dictionary and snippets")
                .accessibilityLabel(isExpanded ? "Hide dictionary and snippets" : "Show dictionary and snippets")
            }
        }
        .padding(.leading, isChild ? 8 : 0)
        .onHover { isHovering = $0 }
    }
}
