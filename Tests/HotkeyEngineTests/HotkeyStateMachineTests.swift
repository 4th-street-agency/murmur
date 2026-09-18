import Foundation
import Testing
@testable import HotkeyEngine

private let t0 = Date(timeIntervalSince1970: 1_000)
private func at(_ offset: TimeInterval) -> Date { t0.addingTimeInterval(offset) }

private func machine() -> HotkeyStateMachine {
    HotkeyStateMachine(holdThreshold: 0.25, doubleTapWindow: 0.3)
}

// MARK: - The threshold

@Test func keyDownArmsTheThresholdRatherThanCapturingImmediately() {
    var m = machine()
    #expect(m.handle(.keyDown(at: at(0))) == .armThreshold)
}

@Test func captureBeginsOnlyOnceTheThresholdElapses() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    #expect(m.handle(.thresholdElapsed(at: at(0.25))) == .beginHold)
}

@Test func releasingBeforeTheThresholdProducesNoTake() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    // .abandon rather than .none: the microphone was opened in anticipation of a hold
    // and something has to tell the controller to close it again.
    #expect(m.handle(.keyUp(at: at(0.1))) == .abandon)
}

@Test func releasingAfterTheThresholdCommits() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.thresholdElapsed(at: at(0.25)))
    #expect(m.handle(.keyUp(at: at(2.0))) == .commit)
}

// MARK: - Chords, the reason the threshold exists

@Test func anotherKeyBeforeTheThresholdAbandonsTheTake() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    #expect(m.handle(.otherKeyDown(at: at(0.05))) == .abandon)
}

@Test func aChordDoesNotCaptureEvenIfTheThresholdFiresLate() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.otherKeyDown(at: at(0.05)))
    #expect(m.handle(.thresholdElapsed(at: at(0.25))) == .none)
}

@Test func releasingAfterAChordCommitsNothing() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.otherKeyDown(at: at(0.05)))
    #expect(m.handle(.keyUp(at: at(0.2))) == .none)
}

@Test func anotherKeyWhileAlreadyCapturingIsIgnored() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.thresholdElapsed(at: at(0.25)))
    #expect(m.handle(.otherKeyDown(at: at(0.5))) == .none)
    #expect(m.handle(.keyUp(at: at(1.0))) == .commit)
}

// MARK: - Latching

@Test func twoQuickPressesLatch() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.keyUp(at: at(0.1)))
    #expect(m.handle(.keyDown(at: at(0.2))) == .beginLatch)
}

@Test func aSecondPressAfterTheWindowArmsTheThresholdAgain() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.keyUp(at: at(0.1)))
    #expect(m.handle(.keyDown(at: at(5.0))) == .armThreshold)
}

@Test func aChordDoesNotArmTheLatch() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.otherKeyDown(at: at(0.05)))
    _ = m.handle(.keyUp(at: at(0.1)))
    #expect(m.handle(.keyDown(at: at(0.2))) == .armThreshold)
}

@Test func releasingWhileLatchedKeepsTheMicrophoneOpen() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.keyUp(at: at(0.1)))
    _ = m.handle(.keyDown(at: at(0.2)))
    #expect(m.handle(.keyUp(at: at(0.3))) == .none)
}

@Test func pressingAgainWhileLatchedCommits() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.keyUp(at: at(0.1)))
    _ = m.handle(.keyDown(at: at(0.2)))
    _ = m.handle(.keyUp(at: at(0.3)))
    #expect(m.handle(.keyDown(at: at(4.0))) == .commit)
}

// MARK: - Cancelling

@Test func escapeWhileCapturingCancels() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.thresholdElapsed(at: at(0.25)))
    #expect(m.handle(.escapePressed) == .cancel)
}

@Test func escapeWhileLatchedCancels() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.keyUp(at: at(0.1)))
    _ = m.handle(.keyDown(at: at(0.2)))
    #expect(m.handle(.escapePressed) == .cancel)
}

@Test func escapeBeforeTheThresholdCancelsNothingButDisarms() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    #expect(m.handle(.escapePressed) == .abandon)
    #expect(m.handle(.thresholdElapsed(at: at(0.25))) == .none)
}

@Test func escapeWhenIdleDoesNothing() {
    var m = machine()
    #expect(m.handle(.escapePressed) == .none)
}

@Test func afterCancellingTheNextPressArmsAFreshThreshold() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.thresholdElapsed(at: at(0.25)))
    _ = m.handle(.escapePressed)
    #expect(m.handle(.keyDown(at: at(1.0))) == .armThreshold)
}

// MARK: - Stray input

@Test func releasingWithoutPressingDoesNothing() {
    var m = machine()
    #expect(m.handle(.keyUp(at: at(0))) == .none)
}

@Test func aStrayThresholdWhenIdleDoesNothing() {
    var m = machine()
    #expect(m.handle(.thresholdElapsed(at: at(0.25))) == .none)
}

@Test func anotherKeyWhenIdleDoesNothing() {
    var m = machine()
    #expect(m.handle(.otherKeyDown(at: at(0))) == .none)
}
