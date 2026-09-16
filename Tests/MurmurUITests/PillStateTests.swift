import Testing
@testable import MurmurUI

@Test func onlyCapturingStatesShowAWaveform() {
    #expect(PillState.listening.showsWaveform)
    #expect(PillState.latched.showsWaveform)
    #expect(!PillState.settled(text: "On my way.").showsWaveform)
    #expect(!PillState.hidden.showsWaveform)
}

@Test func onlyCapturingStatesShowTheRedDot() {
    #expect(PillState.listening.showsCaptureDot)
    #expect(!PillState.settled(text: "x").showsCaptureDot)
}

@Test func latchedStateOffersCancelAndCommit() {
    #expect(PillState.latched.showsLatchControls)
    #expect(!PillState.listening.showsLatchControls)
}

@Test func settledStateExposesItsTextForCopying() {
    #expect(PillState.settled(text: "Ship it on Friday.").copyableText == "Ship it on Friday.")
    #expect(PillState.listening.copyableText == nil)
}

@Test func errorStateExposesItsMessageForCopying() {
    #expect(PillState.error(message: "secure input is enabled").copyableText
            == "secure input is enabled")
}
