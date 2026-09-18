import Foundation
import UserNotifications

/// Nudges before a meeting starts, with a way to begin the note from the notification.
///
/// The reminder is worth little on its own: knowing a meeting starts in five minutes is
/// not the problem, having notes running when it does is. So the notification carries the
/// action, and tapping it opens a note already titled for that meeting.
@MainActor
public final class MeetingReminders {
    public nonisolated static let categoryID = "murmur.meeting"
    public nonisolated static let takeNotesActionID = "murmur.takeNotes"
    public nonisolated static let meetingIDKey = "murmur.meetingID"
    /// Posted when the user chooses to take notes from a reminder.
    public nonisolated static let takeNotesRequested =
        Notification.Name("murmur.takeNotesRequested")

    private let center = UNUserNotificationCenter.current()

    public init() {}

    /// Registers the notification's action. Safe to call more than once.
    public func registerCategory() {
        let takeNotes = UNNotificationAction(
            identifier: Self.takeNotesActionID,
            title: "Take notes",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [takeNotes],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    public func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    @discardableResult
    public func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Replaces every scheduled reminder with one per upcoming meeting.
    ///
    /// Replacing rather than adding, because the calendar is the source of truth: a
    /// meeting moved or cancelled must not leave its old reminder behind to fire at a time
    /// nothing is happening.
    public func schedule(for meetings: [Meeting], minutesBefore: Int, now: Date = Date()) async {
        center.removeAllPendingNotificationRequests()
        guard minutesBefore > 0 else { return }

        for meeting in Self.remindable(meetings, minutesBefore: minutesBefore, now: now) {
            let fireAt = meeting.startsAt.addingTimeInterval(TimeInterval(-minutesBefore * 60))
            let content = UNMutableNotificationContent()
            content.title = meeting.title
            content.body = "Starts in \(minutesBefore) minutes."
                + (meeting.attendees.isEmpty ? "" : " With \(Self.listed(meeting.attendees)).")
            content.categoryIdentifier = Self.categoryID
            content.userInfo = [Self.meetingIDKey: meeting.id]
            content.sound = .default

            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: fireAt)
            let request = UNNotificationRequest(
                identifier: meeting.id,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            )
            try? await center.add(request)
        }
    }

    public func cancelAll() {
        center.removeAllPendingNotificationRequests()
    }

    /// The meetings a reminder can still usefully fire for.
    ///
    /// A meeting whose reminder time has already passed is skipped rather than fired
    /// immediately: a notification saying a meeting starts in five minutes, delivered
    /// after it started, is worse than silence.
    static func remindable(
        _ meetings: [Meeting], minutesBefore: Int, now: Date
    ) -> [Meeting] {
        meetings.filter { meeting in
            meeting.startsAt.addingTimeInterval(TimeInterval(-minutesBefore * 60)) > now
        }
    }

    /// "Trevor", "Trevor and Sara", "Trevor, Sara and 2 others".
    static func listed(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return "\(names[0]), \(names[1]) and \(names.count - 2) others"
        }
    }
}
