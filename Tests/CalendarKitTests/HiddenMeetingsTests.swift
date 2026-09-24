import Foundation
import Testing
@testable import CalendarKit

private func meeting(_ id: String, _ title: String = "A meeting") -> Meeting {
    Meeting(id: id, title: title, startsAt: Date(), endsAt: Date(), attendees: [], joinURL: nil)
}

@Test func nothingIsHiddenWhenEveryMeetingIsShown() {
    let all = [meeting("1"), meeting("2")]
    #expect(MeetingStore.hidden(shown: all, ofAll: all) == 0)
}

@Test func whatIsMissingFromTheListIsCounted() {
    let all = [meeting("1"), meeting("2"), meeting("3")]
    #expect(MeetingStore.hidden(shown: [all[0]], ofAll: all) == 2)
}

@Test func showingNothingHidesEverything() {
    // Choosing no calendars at all, which is a real setting and worth saying out loud.
    let all = [meeting("1"), meeting("2")]
    #expect(MeetingStore.hidden(shown: [], ofAll: all) == 2)
}

@Test func anEmptyCalendarHidesNothing() {
    #expect(MeetingStore.hidden(shown: [], ofAll: []) == 0)
}

@Test func theSameMeetingReadTwiceIsNotCountedAsHidden() {
    // The two queries return separate `Meeting` values for the same event. Comparing by
    // value rather than by identifier would report every single meeting as hidden.
    let shown = [meeting("1", "Weekly")]
    let all = [meeting("1", "Weekly renamed since")]
    #expect(MeetingStore.hidden(shown: shown, ofAll: all) == 0)
}

@Test func onlyTheOnesNotShownAreCountedEvenWhenTheListsOverlap() {
    let all = [meeting("1"), meeting("2"), meeting("3"), meeting("4")]
    let shown = [all[1], all[3]]
    #expect(MeetingStore.hidden(shown: shown, ofAll: all) == 2)
}

@Test func aMeetingThatVanishedBetweenTheTwoQueriesIsNotCountedAsNegative() {
    // The two lists come from two separate EventKit queries a moment apart, so a meeting
    // cancelled in between is in one and not the other. Counting by subtracting the sizes
    // gives a negative number here, which reads as "minus one meeting hidden".
    let all = [meeting("1")]
    let shown = [meeting("1"), meeting("2")]
    #expect(MeetingStore.hidden(shown: shown, ofAll: all) == 0)
}

@Test func theCountIsOfWhichMeetingsAreMissingNotHowManyFewerThereAre() {
    // Same sizes, different meetings: one hidden and one that has gone. Subtraction says
    // none are hidden.
    let shown = [meeting("1")]
    let all = [meeting("2")]
    #expect(MeetingStore.hidden(shown: shown, ofAll: all) == 1)
}
