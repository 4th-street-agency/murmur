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

// The reason and the take are two different payloads. Spec 4.1 requires the pill to show
// the reason while the copy button hands back the words, so a refused take can be pasted
// by hand. A single field cannot express both.
@Test func anErrorShowsTheReasonButCopiesTheWords() {
    let state = PillState.error(message: "Password field. Copy to paste.",
                                text: "On my way, there in ten.")
    #expect(state.displayText == "Password field. Copy to paste.")
    #expect(state.copyableText == "On my way, there in ten.")
}

@Test func anErrorWithNothingToRecoverOffersNoCopy() {
    let state = PillState.error(message: "Could not start the microphone.", text: nil)
    #expect(state.displayText == "Could not start the microphone.")
    #expect(state.copyableText == nil)
}

@Test func transcribingShowsAWaveformButNoCaptureDotOrControls() {
    #expect(PillState.transcribing.showsWaveform)
    #expect(!PillState.transcribing.showsCaptureDot)
    #expect(!PillState.transcribing.showsLatchControls)
    #expect(PillState.transcribing.copyableText == nil)
}

@Test func theErrorStateShowsNoWaveformAndNoLatchControls() {
    let state = PillState.error(message: "x", text: "y")
    #expect(!state.showsWaveform)
    #expect(!state.showsCaptureDot)
    #expect(!state.showsLatchControls)
}

// Drives `.animation(value:)`. If same-case-different-payload compared equal, the pill
// would not animate between two settled takes.
@Test func statesOfTheSameCaseWithDifferentTextAreNotEqual() {
    #expect(PillState.settled(text: "A") != PillState.settled(text: "B"))
    #expect(PillState.error(message: "m", text: "A") != PillState.error(message: "m", text: "B"))
}

@Test func aZeroWidthBufferStillHasOneBar() {
    #expect(WaveformBuffer(barCount: 0).bars.count == 1)
}
