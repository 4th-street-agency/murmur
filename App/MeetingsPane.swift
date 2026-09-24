import AppKit
import CalendarKit
import MurmurCore
import SwiftUI

@MainActor
final class MeetingsModel: ObservableObject {
    @Published private(set) var meetings: [Meeting] = []
    @Published private(set) var access: MeetingStore.Access = .notRequested
    @Published private(set) var isLoading = false

    /// The calendars this Mac can see, for the setting that narrows them.
    @Published private(set) var calendars: [CalendarSource] = []
    /// How many meetings the calendar filter is keeping off this list.
    @Published private(set) var hiddenByFilter = 0

    private let store = MeetingStore()
    private let reminders = MeetingReminders()
    /// Built on first use, never at init.
    ///
    /// This model is a `@StateObject`, so its properties are created while the scene is
    /// being built, and making an `NSPanel` at that moment stopped the main window from
    /// ever appearing: the app launched, ran, and showed nothing. Found by launching it.
    private lazy var panel = MeetingReminderPanel()

    /// Kept in sync from settings so a changed lead time applies without a relaunch.
    var remindsBeforeMeetings = true
    var reminderMinutesBefore = 5
    /// Which calendars are worth reminding about. Nil means all of them.
    var calendarIDs: Set<String>? { didSet { if calendarIDs != oldValue { refresh() } } }

    /// Meetings already put on screen, so a reminder is shown once rather than every tick.
    private var reminded: Set<String> = []
    private var ticker: Task<Void, Never>?
    private var calendarObserver: NSObjectProtocol?

    func refresh() {
        access = store.access
        guard access == .granted else { return }
        isLoading = true
        let ids = calendarIDs
        Task {
            meetings = await store.upcoming(calendarIDs: ids)
            calendars = await store.calendars()
            hiddenByFilter = await store.hiddenByFilter(calendarIDs: ids)
            isLoading = false
            Log.event("meetings.loaded", [
                "shown": "\(meetings.count)",
                "hidden": "\(hiddenByFilter)",
                "calendars": "\(ids?.count.description ?? "all") of \(calendars.count)",
            ])
            await rescheduleReminders()
        }
    }

    // MARK: - The on-screen reminder

    /// Watches the clock so the card can appear at the right moment.
    ///
    /// A timer rather than a scheduled notification, because the card is drawn by this
    /// app: there is nothing for the system to deliver. Fifteen seconds is close enough
    /// for a reminder measured in minutes and cheap enough to leave running.
    func startWatching() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                await self?.tick()
                // A backstop for anything the change notification misses, at two minutes
                // rather than five: a reminder five minutes ahead of a meeting added four
                // minutes before it starts would otherwise never fire at all.
                ticks += 1
                if ticks % 8 == 0 { self?.refresh() }
                try? await Task.sleep(for: .seconds(15))
            }
        }

        // The real fix for a stale list. A meeting created, moved or cancelled while the
        // app is running should be known about at once, not at the next sweep. Found by
        // making a meeting three minutes out and watching no card arrive.
        if calendarObserver == nil {
            calendarObserver = NotificationCenter.default.addObserver(
                forName: MeetingStore.changed, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
    }

    private func tick() {
        guard remindsBeforeMeetings, access == .granted else { return }
        let now = Date()
        let lead = TimeInterval(reminderMinutesBefore * 60)
        // Anything already well underway is not worth interrupting for; two minutes of
        // grace covers a reminder that fires just as a meeting begins.
        guard let due = meetings.first(where: {
            !reminded.contains($0.id)
                && $0.startsAt > now.addingTimeInterval(-120)
                && $0.startsAt <= now.addingTimeInterval(lead)
        }) else { return }

        reminded.insert(due.id)
        Log.event("reminder.shown", ["title": due.title, "hasLink": "\(due.joinURL != nil)"])
        panel.show(due) { meeting in
            // Joins the call and nothing else. Opening a note here was presumptuous: the
            // note is usually already open, because preparing for the meeting is what you
            // were doing when the reminder arrived, and starting a second one on top of it
            // is worse than doing nothing.
            Log.event("reminder.join", ["title": meeting.title])
            if let url = meeting.joinURL { NSWorkspace.shared.open(url) }
        }
    }

    func meeting(withID id: String) -> Meeting? { meetings.first { $0.id == id } }

    /// Clears any notifications left over from when the reminder was a banner.
    ///
    /// The reminder is drawn on screen now. Scheduling both would mean two nudges for one
    /// meeting, and the banner is the one that cannot be acted on once it has gone.
    func rescheduleReminders() async {
        reminders.cancelAll()
    }

    func connect() {
        Task {
            access = await store.requestAccess()
            refresh()
        }
    }
}

struct MeetingsPane: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var notetaker: NotetakerModel
    @ObservedObject var model: MeetingsModel
    /// Called after a note is started, so the window can show it.
    let onStartNote: () -> Void

    var body: some View {
        PaneCanvas {
            PaneHeader(
                title: "Meetings",
                subtitle: "Your calendar, so a note starts with the right title and the right people."
            )
            switch model.access {
            case .granted: granted
            case .notRequested: askForAccess
            case .denied: denied
            }
        }
        .onAppear {
            model.remindsBeforeMeetings = settings.document.remindsBeforeMeetings
            model.reminderMinutesBefore = settings.document.reminderMinutesBefore
            model.refresh()
        }
        .onChange(of: settings.document.remindsBeforeMeetings) { _, new in
            model.remindsBeforeMeetings = new
            Task { await model.rescheduleReminders() }
        }
        .onChange(of: settings.document.reminderMinutesBefore) { _, new in
            model.reminderMinutesBefore = new
            Task { await model.rescheduleReminders() }
        }
    }

    @ViewBuilder private var granted: some View {
        // Said before the list, and on an empty screen too. The calendar filter is an
        // allowlist, so a calendar added to this Mac after the choice was made is silently
        // not in it, and a week full of meetings shows as nothing scheduled with no clue
        // why. This is the clue.
        if model.hiddenByFilter > 0 { filterNotice }

        if model.meetings.isEmpty {
            emptyState(
                model.hiddenByFilter > 0 ? "Nothing on the calendars you chose" : "Nothing scheduled",
                model.hiddenByFilter > 0
                    ? "There are meetings in the next seven days, but they are on calendars Murmur has been told to skip."
                    : "No meetings in the next seven days, or none on the calendars this Mac syncs."
            )
        } else {
            LazyVStack(spacing: 8) {
                ForEach(groupedByDay, id: \.0) { day, meetings in
                    Text(day)
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                    ForEach(meetings) { meeting in
                        MeetingRow(
                            meeting: meeting,
                            templates: settings.templates,
                            suggested: NoteTemplate.suggested(
                                for: meeting.title, from: settings.templates)
                        ) { template in start(meeting, template: template) }
                    }
                }
            }
        }
    }

    /// How many meetings the filter is withholding, and the way to change it.
    private var filterNotice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "calendar.badge.exclamationmark").font(.system(size: 12))
            Text(model.hiddenByFilter == 1
                ? "1 more meeting is on a calendar you have turned off."
                : "\(model.hiddenByFilter) more meetings are on calendars you have turned off.")
                .font(.system(size: 12))
            Spacer(minLength: 8)
            Button("Choose calendars") {
                NotificationCenter.default.post(name: .settingsRequested, object: nil)
            }
                .buttonStyle(.link)
                .font(.system(size: 12))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowRadius)
                .fill(Color.orange.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.rowRadius)
                        .strokeBorder(Color.orange.opacity(0.30), lineWidth: 1)))
    }

    private var askForAccess: some View {
        emptyState(
            "Connect your calendar",
            "Murmur reads the calendars already on this Mac, including a Google account you have added to macOS Calendar. Nothing is uploaded and no password is stored."
        ) {
            Button("Connect calendar") { model.connect() }
                .buttonStyle(.borderedProminent)
        }
    }

    private var denied: some View {
        emptyState(
            "Calendar access is off",
            "Turn Murmur on under Privacy and Security, then Calendars, in System Settings."
        ) {
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    private func emptyState(
        _ title: String, _ detail: String, @ViewBuilder action: () -> some View = { EmptyView() }
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(detail).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            action()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.groupRadius).fill(Theme.inset))
    }

    private var groupedByDay: [(String, [Meeting])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: model.meetings) { meeting -> String in
            if calendar.isDateInToday(meeting.startsAt) { return "Today" }
            if calendar.isDateInTomorrow(meeting.startsAt) { return "Tomorrow" }
            return meeting.startsAt.formatted(.dateTime.weekday(.wide).month().day())
        }
        // Chronological, not alphabetical: "Today" must come before "Tomorrow".
        return grouped
            .sorted { ($0.value.first?.startsAt ?? .distantFuture) < ($1.value.first?.startsAt ?? .distantFuture) }
            .map { ($0.key, $0.value) }
    }

    private func start(_ meeting: Meeting, template: NoteTemplate?) {
        notetaker.startNote(from: meeting, template: template)
        onStartNote()
    }
}

private struct MeetingRow: View {
    let meeting: Meeting
    let templates: [NoteTemplate]
    /// Guessed from the title, so the common case is one click.
    let suggested: NoteTemplate?
    let start: (NoteTemplate?) -> Void

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.accentColor)
                .frame(width: 3, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(meeting.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                HStack(spacing: 6) {
                    Text(meeting.startsAt, format: .dateTime.hour().minute())
                    Text("·")
                    Text(meeting.durationText)
                    if !meeting.attendees.isEmpty {
                        Text("·")
                        Text("\(meeting.attendees.count) people")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }

            Spacer()

            if let joinURL = meeting.joinURL {
                Button("Join") { NSWorkspace.shared.open(joinURL) }
                    .buttonStyle(.bordered)
            }
            Menu {
                ForEach(templates) { template in
                    Button(template.name) { start(template) }
                }
            } label: {
                Text(suggested.map { "Take notes · \($0.name)" } ?? "Take notes")
            } primaryAction: {
                start(suggested)
            }
            .menuStyle(.button)
            .buttonStyle(PrimaryPill())
            .fixedSize()
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.rowRadius).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.rowRadius).strokeBorder(Theme.hairline, lineWidth: 1))
    }
}
