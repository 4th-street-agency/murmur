import Foundation
import Testing
@testable import MurmurCore

@Test func loggingIsOffWhileTestsRun() {
    // This file is itself the evidence: if the detection is wrong, a suite that exercises
    // failure paths writes hundreds of lines into the log the running app shares, in one
    // millisecond, on top of the events a real bug report needs.
    #expect(Log.isTesting)
    #expect(!Log.isEnabled)
}

@Test func theLogFileIsNotTouchedByATestRun() throws {
    let url = Log.fileURL
    let before = try? Data(contentsOf: url)
    Log.failure("test.should.not.appear", ["marker": "quiet-under-test"])
    // The write is queued, so give the queue a chance to have done the wrong thing.
    Thread.sleep(forTimeInterval: 0.2)
    let after = try? Data(contentsOf: url)
    #expect(before?.count == after?.count)
    if let after, let text = String(data: after, encoding: .utf8) {
        #expect(!text.contains("quiet-under-test"))
    }
}
