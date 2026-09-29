import Foundation
import Testing
@testable import MurmurMCP

@Test func aGeneratedTokenIsLongAndNotTheSameTwice() {
    let one = MCPToken.generate()
    let two = MCPToken.generate()
    #expect(one.count == 64)
    #expect(one != two)
}

@Test func theRightTokenMatches() {
    #expect(MCPToken.matches("abc123", "abc123"))
}

@Test func theWrongTokenDoesNot() {
    #expect(!MCPToken.matches("abc124", "abc123"))
    #expect(!MCPToken.matches("", "abc123"))
    #expect(!MCPToken.matches(nil, "abc123"))
}

@Test func aPrefixOfTheTokenIsNotEnough() {
    // The attack this shape exists to refuse: guessing a secret one byte at a time.
    #expect(!MCPToken.matches("abc", "abc123"))
    #expect(!MCPToken.matches("abc1234", "abc123"))
}

@Test func theComparisonRunsToTheEndWhateverTheLengths() {
    // Not a timing measurement, which would be flaky. What is asserted is that every
    // length pairing is answered rather than short-circuited into a crash or a true.
    for given in ["", "a", "abc123", "abc123456789", String(repeating: "x", count: 500)] {
        #expect(MCPToken.matches(given, "abc123") == (given == "abc123"))
    }
}

@Test func anEnvironmentTokenIsUsedAsGiven() throws {
    // So a token can come from whatever already manages secrets, without this writing one
    // to disk at all.
    let key = "MURMUR_MCP_TOKEN"
    let previous = ProcessInfo.processInfo.environment[key]
    setenv(key, "from-the-environment", 1)
    defer {
        if let previous { setenv(key, previous, 1) } else { unsetenv(key) }
    }
    #expect(MCPToken.resolve() == "from-the-environment")
}
