import EventKit
import Foundation

/// One entry from the user's calendar.
public struct Meeting: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let startsAt: Date
    public let endsAt: Date
    public let attendees: [String]
    /// A video call link found on the event, if there is one.
    public let joinURL: URL?

    public init(
        id: String, title: String, startsAt: Date, endsAt: Date,
        attendees: [String], joinURL: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.attendees = attendees
        self.joinURL = joinURL
    }

    public var duration: TimeInterval { endsAt.timeIntervalSince(startsAt) }

    /// "30 min", or "1h 30m" once it passes an hour.
    public var durationText: String {
        let minutes = max(Int(duration / 60), 0)
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }
}

/// One of the calendars on this Mac, as something to switch on or off.
public struct CalendarSource: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    /// The account it comes from, so two calendars called "Calendar" can be told apart.
    public let account: String

    public init(id: String, title: String, account: String) {
        self.id = id
        self.title = title
        self.account = account
    }
}

/// Reads meetings from the calendars already on this Mac.
///
/// EventKit rather than a Google OAuth flow. The design spec originally called for
/// talking to Google directly, which means a consent screen, PKCE, a loopback listener
/// and refresh tokens to keep working. macOS already holds the user's Google calendar if
/// they have added the account, so EventKit reads it with one permission prompt and no
/// credentials of our own to store or leak.
public actor MeetingStore {
    private let store = EKEventStore()

    public init() {}

    /// Posted by EventKit when anything in the calendar database changes.
    ///
    /// Re-exported so the app can watch for it without importing EventKit, and so the
    /// dependency on Apple's name lives in one place.
    public nonisolated static let changed = Notification.Name.EKEventStoreChanged

    public enum Access: Sendable, Equatable {
        case granted
        case denied
        case notRequested
    }

    public nonisolated var access: Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .notRequested
        default: .denied
        }
    }

    @discardableResult
    public func requestAccess() async -> Access {
        guard access != .granted else { return .granted }
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        return granted ? .granted : .denied
    }

    /// Every calendar this Mac can see, by account then name.
    public func calendars() -> [CalendarSource] {
        guard access == .granted else { return [] }
        return store.calendars(for: .event)
            .map {
                CalendarSource(
                    id: $0.calendarIdentifier,
                    title: $0.title,
                    account: $0.source?.title ?? "")
            }
            .sorted { left, right in
                let byAccount = left.account.localizedCaseInsensitiveCompare(right.account)
                if byAccount != .orderedSame { return byAccount == .orderedAscending }
                return left.title.localizedCaseInsensitiveCompare(right.title) == .orderedAscending
            }
    }

    /// Meetings starting within the next `days`, soonest first.
    ///
    /// All-day events are dropped: they are birthdays and holidays, not things to take
    /// notes in.
    ///
    /// `calendarIDs` nil means every calendar, which is what a user who has never opened
    /// the setting expects. An empty set means none, which is a choice rather than an
    /// oversight and is honoured as one.
    /// How many meetings the calendar filter is keeping off the list.
    ///
    /// The filter is an allowlist, so a calendar added to this Mac after the choice was
    /// made is silently not in it. That is how a week full of meetings shows an empty
    /// screen with nothing to say why. This counts what is being withheld so the app can
    /// say so instead.
    public func hiddenByFilter(
        days: Int = 7, from now: Date = Date(), calendarIDs: Set<String>?
    ) -> Int {
        guard access == .granted, calendarIDs != nil else { return 0 }
        return Self.hidden(
            shown: upcoming(days: days, from: now, calendarIDs: calendarIDs),
            ofAll: upcoming(days: days, from: now, calendarIDs: nil))
    }

    /// How many of `all` the list is not showing.
    ///
    /// Separated from the two EventKit queries so the counting can be tested. Compared by
    /// identifier rather than by value: the same meeting read twice is two `Meeting`
    /// values, and comparing those would report every meeting as hidden.
    static func hidden(shown: [Meeting], ofAll all: [Meeting]) -> Int {
        let visible = Set(shown.map(\.id))
        return all.filter { !visible.contains($0.id) }.count
    }

    public func upcoming(
        days: Int = 7, from now: Date = Date(), calendarIDs: Set<String>? = nil
    ) -> [Meeting] {
        guard access == .granted else { return [] }
        let end = Calendar.current.date(byAdding: .day, value: days, to: now) ?? now

        var chosen: [EKCalendar]?
        if let calendarIDs {
            guard !calendarIDs.isEmpty else { return [] }
            chosen = store.calendars(for: .event)
                .filter { calendarIDs.contains($0.calendarIdentifier) }
            // Every chosen calendar has since been removed. Passing an empty array to
            // EventKit means "all of them", which would turn a narrowed setting into the
            // opposite of itself.
            if chosen?.isEmpty == true { return [] }
        }
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: chosen)
        return store.events(matching: predicate)
            .filter { !$0.isAllDay }
            .sorted { $0.startDate < $1.startDate }
            .map(Self.meeting(from:))
    }

    static func meeting(from event: EKEvent) -> Meeting {
        let attendees = (event.attendees ?? []).compactMap { participant -> String? in
            if let name = participant.name, !name.isEmpty { return name }
            return participant.url.absoluteString
                .replacingOccurrences(of: "mailto:", with: "")
        }
        return Meeting(
            id: event.eventIdentifier ?? UUID().uuidString,
            title: event.title ?? "Untitled meeting",
            startsAt: event.startDate,
            endsAt: event.endDate,
            attendees: attendees,
            joinURL: joinURL(for: event)
        )
    }

    /// The video call link, wherever the organiser happened to put it.
    ///
    /// Invitations are inconsistent: some set the location, some only mention the link in
    /// the notes, and Apple exposes a dedicated field that is often empty.
    static func joinURL(for event: EKEvent) -> URL? {
        if let url = event.url, Self.isCallLink(url) { return url }
        for text in [event.location, event.notes].compactMap({ $0 }) {
            guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
            else { continue }
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, options: [], range: range) {
                if let url = match.url, Self.isCallLink(url) { return url }
            }
        }
        return nil
    }

    static func isCallLink(_ url: URL) -> Bool {
        let host = url.host()?.lowercased() ?? ""
        return ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                "webex.com", "whereby.com"].contains { host.contains($0) }
    }
}
