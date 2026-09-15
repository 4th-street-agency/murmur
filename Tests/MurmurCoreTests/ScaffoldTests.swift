import Testing
@testable import MurmurCore

@Test func murmurErrorCarriesAReason() {
    let error = MurmurError.transcriptionFailed(reason: "no models")
    #expect(error.reason == "no models")
}
