import Foundation
import Testing
@testable import MurmurCore

private struct Broke: LocalizedError {
    var errorDescription: String? { "the disk said no" }
}

@Test func attemptHandsBackWhatTheWorkReturned() {
    #expect(Log.attempt("test.write") { 7 } == 7)
}

@Test func attemptReturnsNothingWhenTheWorkThrows() {
    let result: Int? = Log.attempt("test.write") { throw Broke() }
    #expect(result == nil)
}

@Test func attemptDoesNotRethrow() {
    // The whole point: it replaces `try?` at call sites that have nothing to do about a
    // failure except leave a record of it.
    var reached = false
    let result: Int? = Log.attempt("test.write") { throw Broke() }
    reached = true
    #expect(result == nil)
    #expect(reached)
}

@Test func theAwaitedFormHandsBackItsValueToo() async {
    let result = await Log.attempt("test.write") { try await Task.sleep(for: .nanoseconds(1)); return 3 }
    #expect(result == 3)
}

@Test func theAwaitedFormReturnsNothingWhenTheWorkThrows() async {
    let result: Int? = await Log.attempt("test.write") { throw Broke() }
    #expect(result == nil)
}
