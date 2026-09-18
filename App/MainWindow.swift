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
        content.onAppear { showingSetup = !settings.document.hasCompletedSetup }
    }

    private var content: some View {
        NavigationSplitView {
            Sidebar(selection: $selection)
        } detail: {
            switch selection {
            case .dictation: DictationPane(settings: settings, delegate: delegate)
            case .notetaker: NotetakerPane(settings: settings, model: notetaker)
            case .meetings:
                MeetingsPane(settings: settings, notetaker: notetaker, model: meetings) {
                    selection = .notetaker
                }
            case .dictionary: DictionaryPane(settings: settings)
            case .snippets: SnippetsPane(settings: settings)
            case .settings: SettingsPane(settings: settings)
            }
        }
        .background(Theme.canvas)
        .frame(minWidth: 980, minHeight: 620)
        // A reminder's "Take notes" arrives here, because the notification is handled by
        // the app delegate, which has no way to reach these models directly.
        .onReceive(NotificationCenter.default.publisher(
            for: MeetingReminders.takeNotesRequested)) { note in
            guard let id = note.userInfo?[MeetingReminders.meetingIDKey] as? String else { return }
            meetings.remindsBeforeMeetings = settings.document.remindsBeforeMeetings
            meetings.reminderMinutesBefore = settings.document.reminderMinutesBefore
            meetings.refresh()
            guard let meeting = meetings.meeting(withID: id) else {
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
        .sheet(isPresented: $showingSetup) {
            OnboardingSheet(settings: settings) { showingSetup = false }
        }
    }
}
