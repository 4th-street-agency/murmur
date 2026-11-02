import Testing
@testable import MediaControl

/// A clock a test can move by hand, so the arming and settle periods can be crossed
/// without waiting for them.
private struct Timeline {
    private let start = ContinuousClock.now
    func at(_ seconds: Int) -> ContinuousClock.Instant { start + .seconds(seconds) }
}

@Suite("Deciding that the call a recording belongs to has ended")
struct MeetingEndDetectorTests {
    /// The load-bearing safety property. A note recorded with no call anywhere near it
    /// must never be stopped by this, because an empty microphone is the normal state of
    /// a Mac and not evidence that anything finished.
    @Test func itNeverEndsARecordingThatNoCallWasEverPartOf() {
        var detector = MeetingEndDetector()
        let time = Timeline()
        for second in stride(from: 0, through: 3600, by: 5) {
            #expect(detector.observe(holders: [], at: time.at(second)) == .watching)
        }
    }

    @Test func itArmsOnceSomethingHasHeldTheMicrophoneLongEnough() {
        var detector = MeetingEndDetector(arming: .seconds(15), settling: .seconds(30))
        let time = Timeline()
        #expect(detector.observe(holders: ["company.thebrowser.dia"], at: time.at(0)) == .watching)
        #expect(detector.observe(holders: ["company.thebrowser.dia"], at: time.at(14)) == .watching)
        #expect(detector.observe(holders: ["company.thebrowser.dia"], at: time.at(15)) == .inACall)
    }

    /// A hold too short to be a call does not arm the detector, so its release cannot end
    /// anything. This is what stops a notification sound or a permission check from
    /// looking like a meeting.
    @Test func itDoesNotArmOnAMomentaryHold() {
        var detector = MeetingEndDetector(arming: .seconds(15), settling: .seconds(30))
        let time = Timeline()
        _ = detector.observe(holders: ["com.apple.systempreferences"], at: time.at(0))
        _ = detector.observe(holders: ["com.apple.systempreferences"], at: time.at(5))
        _ = detector.observe(holders: [], at: time.at(10))
        for second in stride(from: 15, through: 600, by: 5) {
            #expect(detector.observe(holders: [], at: time.at(second)) == .watching)
        }
    }

    /// Arming needs the hold to be continuous. Two short holds either side of a gap are
    /// two short holds, not one long one.
    @Test func itStartsTheArmingClockAgainAfterAGap() {
        var detector = MeetingEndDetector(arming: .seconds(15), settling: .seconds(30))
        let time = Timeline()
        _ = detector.observe(holders: ["x"], at: time.at(0))
        _ = detector.observe(holders: ["x"], at: time.at(10))
        _ = detector.observe(holders: [], at: time.at(11))
        #expect(detector.observe(holders: ["x"], at: time.at(12)) == .watching)
        #expect(detector.observe(holders: ["x"], at: time.at(20)) == .watching)
        #expect(detector.observe(holders: ["x"], at: time.at(27)) == .inACall)
    }

    @Test func itEndsWhenTheCallReleasesTheMicrophoneAndLeavesItAlone() {
        var detector = MeetingEndDetector(arming: .seconds(15), settling: .seconds(30))
        let time = Timeline()
        _ = detector.observe(holders: ["company.thebrowser.dia"], at: time.at(0))
        #expect(detector.observe(holders: ["company.thebrowser.dia"], at: time.at(20)) == .inACall)
        #expect(detector.observe(holders: [], at: time.at(21)) == .inACall)
        #expect(detector.observe(holders: [], at: time.at(50)) == .inACall)
        #expect(detector.observe(holders: [], at: time.at(51)) == .ended)
    }

    /// The reason there is a settle period at all. A call that drops the microphone for a
    /// moment, because the input device changed or the page reloaded, has not ended.
    @Test func itDoesNotEndDuringABlipInTheHold() {
        var detector = MeetingEndDetector(arming: .seconds(15), settling: .seconds(30))
        let time = Timeline()
        _ = detector.observe(holders: ["company.thebrowser.dia"], at: time.at(0))
        _ = detector.observe(holders: ["company.thebrowser.dia"], at: time.at(20))
        #expect(detector.observe(holders: [], at: time.at(25)) == .inACall)
        #expect(detector.observe(holders: ["company.thebrowser.dia"], at: time.at(35)) == .inACall)
        // The settle period starts over, so the earlier gap cannot be added to this one.
        #expect(detector.observe(holders: [], at: time.at(40)) == .inACall)
        #expect(detector.observe(holders: [], at: time.at(69)) == .inACall)
        #expect(detector.observe(holders: [], at: time.at(71)) == .ended)
    }

    /// Anything holding the microphone keeps the recording alive, whether or not it is the
    /// app the call started in. Screen sharing, a second browser window and a switch to
    /// the phone app all look like this, and misreading one of them as the end of the
    /// meeting costs recording that cannot be got back.
    @Test func itKeepsWatchingWhileAnythingElseStillHoldsTheMicrophone() {
        var detector = MeetingEndDetector(arming: .seconds(15), settling: .seconds(30))
        let time = Timeline()
        _ = detector.observe(holders: ["company.thebrowser.dia"], at: time.at(0))
        _ = detector.observe(holders: ["company.thebrowser.dia"], at: time.at(20))
        for second in stride(from: 25, through: 600, by: 5) {
            #expect(detector.observe(holders: ["us.zoom.xos"], at: time.at(second)) == .inACall)
        }
    }

    /// An app that held the microphone before the call is not part of the call, and the
    /// log has to name the right one. Otherwise the first thing this feature is checked
    /// against says a system dialog ended the meeting.
    @Test func itForgetsAHolderThatLetGoBeforeTheCallBegan() {
        var detector = MeetingEndDetector(arming: .seconds(15), settling: .seconds(30))
        let time = Timeline()
        _ = detector.observe(holders: ["com.apple.systempreferences"], at: time.at(0))
        _ = detector.observe(holders: [], at: time.at(5))
        _ = detector.observe(holders: ["company.thebrowser.dia"], at: time.at(10))
        _ = detector.observe(holders: ["company.thebrowser.dia"], at: time.at(30))
        #expect(detector.state == .inACall)
        #expect(detector.callHolders == ["company.thebrowser.dia"])
    }

    @Test func itStaysEndedOnceItHasDecided() {
        var detector = MeetingEndDetector(arming: .seconds(15), settling: .seconds(30))
        let time = Timeline()
        _ = detector.observe(holders: ["x"], at: time.at(0))
        _ = detector.observe(holders: ["x"], at: time.at(20))
        _ = detector.observe(holders: [], at: time.at(21))
        #expect(detector.observe(holders: [], at: time.at(60)) == .ended)
        #expect(detector.observe(holders: ["x"], at: time.at(65)) == .ended)
    }

    /// What the log needs in order to say which app the decision was about, on the first
    /// real call rather than after guessing twice.
    @Test func itRemembersWhatWasHoldingTheMicrophoneWhenItArmed() {
        var detector = MeetingEndDetector(arming: .seconds(15), settling: .seconds(30))
        let time = Timeline()
        _ = detector.observe(holders: ["company.thebrowser.browser.helper"], at: time.at(0))
        _ = detector.observe(holders: ["company.thebrowser.dia"], at: time.at(20))
        #expect(detector.callHolders == [
            "company.thebrowser.browser.helper", "company.thebrowser.dia",
        ])
    }
}
