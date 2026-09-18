import CalendarKit
import MurmurCore
import SwiftUI

/// The app's one window: a sidebar of sections, and the selected section beside it.
struct MainWindow: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var delegate: AppDelegate
    @State private var selection: Pane = .dictation
    @StateObject private var notetaker = NotetakerModel()
    @StateObject private var meetings = MeetingsModel()
    @State private var showingSetup = false

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection)
        } detail: {
            detail
                // The sheet is drawn once, here, rather than by each pane. Its leading
                // corners are rounded because that edge faces the sidebar and has nothing
                // to disagree with. The other three meet the window's own rounded edge,
                // whose radius the window server owns and cannot be read back, so they are
                // left square: a square corner tucked inside a rounded one disappears,
                // while two curves of different radii read as a mistake.
                .background(Theme.card)
                .clipShape(InnerCorners(
                    radius: Theme.cardRadius,
                    corners: [.topLeading, .bottomLeading]
                ))
                .padding(.leading, Theme.sheetInset)
                .background(Theme.canvas)
        }
        .background(Theme.canvas)
        .frame(minWidth: 980, minHeight: 620)
        .onAppear { showingSetup = !settings.document.hasCompletedSetup }
        .sheet(isPresented: $showingSetup) {
            OnboardingSheet(settings: settings) { showingSetup = false }
        }
        // A reminder's "Take notes" arrives here, because the notification is handled by
        // the app delegate, which has no way to reach these models directly.
        .onReceive(NotificationCenter.default.publisher(
            for: MeetingReminders.takeNotesRequested)
        ) { note in
            handleTakeNotes(note)
        }
    }

    @ViewBuilder private var detail: some View {
        switch selection {
        case .dictation: DictationPane(settings: settings, delegate: delegate)
        case .notetaker: NotetakerPane(settings: settings, model: notetaker)
        case .meetings:
            MeetingsPane(settings: settings, notetaker: notetaker, model: meetings) {
                selection = .notetaker
            }
        case .dictionary: DictionaryPane(settings: settings)
        case .snippets: SnippetsPane(settings: settings)
        case .templates: TemplatesPane(settings: settings)
        case .settings: SettingsPane(settings: settings)
        }
    }

    private func handleTakeNotes(_ note: Notification) {
        guard let id = note.userInfo?[MeetingReminders.meetingIDKey] as? String else { return }
        meetings.remindsBeforeMeetings = settings.document.remindsBeforeMeetings
        meetings.reminderMinutesBefore = settings.document.reminderMinutesBefore
        meetings.refresh()
        guard let meeting = meetings.meeting(withID: id) else {
            // The calendar may have changed since the reminder was scheduled. Showing the
            // list is more useful than opening a note for a meeting that no longer exists.
            selection = .meetings
            return
        }
        notetaker.startNote(
            from: meeting,
            template: NoteTemplate.suggested(
                for: meeting.title, from: settings.document.noteTemplates)
        )
        selection = .notetaker
    }
}
