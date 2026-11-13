import CalendarKit
import MurmurCore
import SwiftUI

/// The app's one window: a sidebar of sections, and the selected section beside it.
struct MainWindow: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var delegate: AppDelegate
    // Notes are what the app is opened to do; settings and statistics are things you
    // go and look at.
    @State private var selection: Pane
    @StateObject private var notetaker: NotetakerModel
    @StateObject private var meetings = MeetingsModel()
    @State private var showingSetup = false

    /// The pane and model are parameters only so the snapshot renderer can draw any page
    /// with a note already open. The app passes neither.
    init(
        settings: AppSettings,
        delegate: AppDelegate,
        selection: Pane = .notetaker,
        notetaker: NotetakerModel? = nil
    ) {
        self.settings = settings
        self.delegate = delegate
        _selection = State(initialValue: selection)
        _notetaker = StateObject(wrappedValue: notetaker ?? NotetakerModel())
    }

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection)
        } detail: {
            detail
                // The sheet is drawn once, here, rather than by each pane. Only its top
                // leading corner is rounded: that is the one corner facing into the layout,
                // with the sidebar beside it and the title bar above. Every other corner
                // meets an edge of the window, whose own radius is drawn by the window
                // server and cannot be read back, so rounding them means guessing at a
                // number and being wrong. A square corner tucked inside a rounded one
                // disappears; two curves of different radii do not.
                .background(Theme.card)
                .clipShape(InnerCorners(radius: Theme.cardRadius, corners: [.topLeading]))
                .padding(.leading, Theme.sheetInset)
                .background(Theme.canvas)
        }
        .background(Theme.canvas)
        // The title bar said "Murmur", which the sidebar's own header already says two
        // inches below it. Dropping the title and the toolbar's background leaves the
        // strip as plain canvas, so the window reads as one surface with breathing room
        // at the top rather than as a labelled bar stacked on a sheet.
        .toolbar(removing: .title)
        .toolbarBackground(.hidden, for: .windowToolbar)
        // A quarter of what it was. 980 was wide enough to hold the sidebar and a
        // comfortable detail pane side by side, which made the window impossible to park
        // beside anything else. At this width the split view collapses the sidebar behind
        // its toggle, which is the point: the notetaker is often the narrow thing next to
        // the wide thing you are actually working in.
        .frame(minWidth: 250, minHeight: 420)
        .onAppear {
            showingSetup = !settings.document.hasCompletedSetup
            // Started here rather than in the Meetings pane: a reminder that only worked
            // after you had visited a screen would not be a reminder.
            configureMeetings()
            meetings.refresh()
            meetings.startWatching()
        }
        .onChange(of: settings.document.remindsBeforeMeetings) { _, _ in configureMeetings() }
        .onChange(of: settings.document.reminderMinutesBefore) { _, _ in configureMeetings() }
        .onChange(of: settings.document.meetingCalendarIDs) { _, _ in configureMeetings() }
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
        // Cmd-N works from any pane, so it switches to the notetaker before starting.
        .onReceive(NotificationCenter.default.publisher(for: .newBlankNoteRequested)) { _ in
            selection = .notetaker
            notetaker.newNote(template: .blank)
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsRequested)) { _ in
            selection = .settings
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
        case .settings:
            SettingsPane(
                settings: settings,
                meetings: meetings,
                delegateStatus: delegate.status,
                dictationEnabled: Binding(
                    get: { delegate.dictationEnabled },
                    set: { delegate.dictationEnabled = $0 }))
        }
    }

    /// Hands the meeting settings to the model, which is what decides when to remind.
    private func configureMeetings() {
        meetings.remindsBeforeMeetings = settings.document.remindsBeforeMeetings
        meetings.reminderMinutesBefore = settings.document.reminderMinutesBefore
        meetings.calendarIDs = settings.document.meetingCalendarIDs.map(Set.init)
    }

    private func handleTakeNotes(_ note: Notification) {
        guard let id = note.userInfo?[MeetingReminders.meetingIDKey] as? String else { return }
        configureMeetings()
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
                for: meeting.title, from: settings.templates)
        )
        selection = .notetaker
    }
}
