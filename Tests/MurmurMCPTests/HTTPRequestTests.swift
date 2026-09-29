import Foundation
import Testing
@testable import MurmurMCP

private func request(_ text: String) -> HTTPRequest? { HTTPRequest(Data(text.utf8)) }

@Test func aWholePostIsRead() {
    let body = #"{"jsonrpc":"2.0"}"#
    let parsed = request("POST /mcp HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)")
    #expect(parsed?.method == "POST")
    #expect(parsed?.path == "/mcp")
    #expect(String(data: parsed?.body ?? Data(), encoding: .utf8) == body)
}

@Test func aHalfArrivedBodyIsNotAnswered() {
    // A POST does not always land in one packet. Answering half a message leaves the
    // client waiting for a reply that was already sent to nothing.
    #expect(request("POST /mcp HTTP/1.1\r\nContent-Length: 40\r\n\r\n{\"jsonrpc\"") == nil)
}

@Test func headersThatHaveNotFinishedArrivingAreNotAnswered() {
    #expect(request("POST /mcp HTTP/1.1\r\nContent-Len") == nil)
}

@Test func theBearerTokenIsRead() {
    let parsed = request("POST /mcp HTTP/1.1\r\nAuthorization: Bearer secret\r\nContent-Length: 0\r\n\r\n")
    #expect(parsed?.bearer == "secret")
}

@Test func headerNamesAreNotCaseSensitive() {
    // Clients write them however they like, and a platform sending "content-length" must
    // not look like a message that never finished arriving.
    let body = "{}"
    let parsed = request("POST /mcp HTTP/1.1\r\ncontent-length: \(body.utf8.count)\r\nauthorization: Bearer s\r\n\r\n\(body)")
    #expect(parsed?.bearer == "s")
    #expect(parsed?.body.count == 2)
}

@Test func aGetIsReadToo() {
    #expect(request("GET /mcp HTTP/1.1\r\n\r\n")?.method == "GET")
}

@Test func anythingLongerThanTheLengthIsTrimmedToIt() {
    // Two requests on one connection: the second must not be read as part of the first.
    let parsed = request("POST /mcp HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}POST /again")
    #expect(String(data: parsed?.body ?? Data(), encoding: .utf8) == "{}")
}
