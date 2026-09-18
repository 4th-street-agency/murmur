import EventKit
import Foundation
import Testing
@testable import CalendarKit

struct MeetingTests {
    private func meeting(minutes: Int) -> Meeting {
        let start = Date(timeIntervalSince1970: 0)
        return Meeting(id: "x", title: "T", startsAt: start,
                       endsAt: start.addingTimeInterval(TimeInterval(minutes * 60)),
                       attendees: [])
    }

    @Test func itDescribesShortDurationsInMinutes() {
        #expect(meeting(minutes: 30).durationText == "30 min")
        #expect(meeting(minutes: 45).durationText == "45 min")
    }

    @Test func itDescribesLongerDurationsInHours() {
        #expect(meeting(minutes: 60).durationText == "1h")
        #expect(meeting(minutes: 90).durationText == "1h 30m")
        #expect(meeting(minutes: 120).durationText == "2h")
    }

    @Test func aZeroLengthMeetingDoesNotProduceNonsense() {
        #expect(meeting(minutes: 0).durationText == "0 min")
    }

    /// Invitations put the call link in whichever field the organiser's tool chose, so the
    /// recogniser has to be about the host rather than the field.
    @Test func itRecognisesTheCommonCallHosts() {
        for link in ["https://zoom.us/j/123", "https://meet.google.com/abc-defg-hij",
                     "https://teams.microsoft.com/l/meetup-join/x",
                     "https://company.webex.com/meet/x"] {
            #expect(MeetingStore.isCallLink(URL(string: link)!), "missed \(link)")
        }
    }

    @Test func itIgnoresOrdinaryLinks() {
        for link in ["https://example.com", "https://docs.google.com/document/d/x",
                     "https://github.com/anthropics"] {
            #expect(!MeetingStore.isCallLink(URL(string: link)!), "wrongly matched \(link)")
        }
    }

    @Test func itFindsACallLinkBuriedInTheNotes() {
        let event = EKEvent(eventStore: EKEventStore())
        event.notes = "Agenda attached.\nJoin: https://meet.google.com/abc-defg-hij\nThanks"
        #expect(MeetingStore.joinURL(for: event)?.host() == "meet.google.com")
    }

    @Test func itFindsNoLinkWhenThereIsNone() {
        let event = EKEvent(eventStore: EKEventStore())
        event.notes = "Bring the warranty PDFs."
        #expect(MeetingStore.joinURL(for: event) == nil)
    }
}

@MainActor
struct MeetingReminderTests {
    private func meeting(startingIn minutes: Int, from now: Date) -> Meeting {
        let start = now.addingTimeInterval(TimeInterval(minutes * 60))
        return Meeting(id: "m\(minutes)", title: "M", startsAt: start,
                       endsAt: start.addingTimeInterval(1800), attendees: [])
    }

    /// A reminder saying a meeting starts in five minutes, delivered after it started, is
    /// worse than silence.
    @Test func itSkipsMeetingsWhoseReminderTimeHasPassed() {
        let now = Date()
        let meetings = [
            meeting(startingIn: -30, from: now),
            meeting(startingIn: 2, from: now),
            meeting(startingIn: 30, from: now),
        ]
        let remindable = MeetingReminders.remindable(meetings, minutesBefore: 5, now: now)
        #expect(remindable.map(\.id) == ["m30"])
    }

    @Test func aMeetingExactlyAtTheBoundaryIsNotRemindedLate() {
        let now = Date()
        #expect(MeetingReminders.remindable(
            [meeting(startingIn: 5, from: now)], minutesBefore: 5, now: now).isEmpty)
    }

    @Test func aLongerLeadTimeIncludesMoreMeetings() {
        let now = Date()
        let meetings = [meeting(startingIn: 10, from: now), meeting(startingIn: 45, from: now)]
        #expect(MeetingReminders.remindable(meetings, minutesBefore: 5, now: now).count == 2)
        #expect(MeetingReminders.remindable(meetings, minutesBefore: 30, now: now).count == 1)
    }

    @Test func itNamesAttendeesWithoutRecitingAllOfThem() {
        #expect(MeetingReminders.listed([]) == "")
        #expect(MeetingReminders.listed(["Trevor"]) == "Trevor")
        #expect(MeetingReminders.listed(["Trevor", "Sara"]) == "Trevor and Sara")
        #expect(MeetingReminders.listed(["Trevor", "Sara", "Karol", "Samir"])
                == "Trevor, Sara and 2 others")
    }
}
