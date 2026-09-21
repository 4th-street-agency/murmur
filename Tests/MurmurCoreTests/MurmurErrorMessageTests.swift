import Foundation
import Testing
@testable import MurmurCore

/// The app shows failures by interpolating `localizedDescription`. That is the string a
/// user reads, so it is the string worth testing, not `reason`, which was always right.
@Test func aFailureReadsAsTheSentenceItWasGiven() {
    let error = MurmurError.captureFailed(reason: "no input device available")
    #expect(error.localizedDescription == "no input device available")
}

@Test func everyCaseCarriesItsReasonIntoTheMessage() {
    let cases: [MurmurError] = [
        .transcriptionFailed(reason: "one"),
        .captureFailed(reason: "two"),
        .injectionRefused(reason: "three"),
        .vaultUnavailable(reason: "four"),
    ]
    #expect(cases.map(\.localizedDescription) == ["one", "two", "three", "four"])
}

@Test func theMessageNeverFallsBackToTheTypeName() {
    // The exact failure this guards: without LocalizedError, localizedDescription reads
    // "The operation couldn't be completed. (MurmurCore.MurmurError error 0.)"
    let message = MurmurError.vaultUnavailable(reason: "the folder is read only")
        .localizedDescription
    #expect(!message.contains("MurmurError"))
    #expect(!message.contains("couldn't be completed"))
}

/// Crossing the `Error` boundary is where the conformance actually gets used, and where
/// it would be lost if someone re-declared the enum without it.
@Test func theMessageSurvivesBeingThrownAndCaught() {
    func throwing() throws { throw MurmurError.transcriptionFailed(reason: "model not loaded") }
    #expect(throws: MurmurError.self) { try throwing() }
    do {
        try throwing()
    } catch {
        #expect(error.localizedDescription == "model not loaded")
    }
}
