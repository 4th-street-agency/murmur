import CalendarKit
import MurmurCore
import SwiftUI

@MainActor
final class MeetingsModel: ObservableObject {
    @Published private(set) var meetings: [Meeting] = []
    @Published private(set) var access: MeetingStore.Access = .notRequested
    @Published private(set) var isLoading = false

    private let store = MeetingStore()
    private let reminders = MeetingReminders()

    /// Kept in sync from settings so a changed lead time reschedules without a relaunch.
    var remindsBeforeMeetings = true
    var reminderMinutesBefore = 5

    func refresh() {
        access = store.access
        guard access == .granted else { return }
        isLoading = true
        Task {
            meetings = await store.upcoming()
            isLoading = false
            await rescheduleReminders()
        }
    }

    func meeting(withID id: String) -> Meeting? { meetings.first { $0.id == id } }

    func rescheduleReminders() async {
        reminders.registerCategory()
        guard remindsBeforeMeetings else {
            reminders.cancelAll()
            return
        }
        if await reminders.authorizationStatus() == .notDetermined {
            await reminders.requestAuthorization()
        }
        await reminders.schedule(for: meetings, minutesBefore: reminderMinutesBefore)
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
        if model.meetings.isEmpty {
            emptyState(
                "Nothing scheduled",
                "No meetings in the next seven days, or none on the calendars this Mac syncs."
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
                            templates: settings.document.noteTemplates,
                            suggested: NoteTemplate.suggested(
                                for: meeting.title, from: settings.document.noteTemplates)
                        ) { template in start(meeting, template: template) }
                    }
                }
            }
        }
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
