import Foundation
import Testing
import MurmurCore
@testable import Vault

private var referenceDate: Date {
    var components = DateComponents()
    components.year = 2026; components.month = 9; components.day = 15
    components.hour = 15; components.minute = 42
    // Built in the machine's own zone, not a fixed one. The formatters under test use the
    // system zone, which is correct product behaviour: a dictation log should be stamped in
    // the writer's local time. Pinning a zone here instead made the test pass only in that
    // zone — it failed on a machine in America/Chicago.
    components.timeZone = .current
    return Calendar(identifier: .gregorian).date(from: components)!
}

private func take(text: String = "On my way.", app: String = "Messages") -> DictationTake {
    DictationTake(
        startedAt: referenceDate,
        text: text,
        appName: app,
        appBundleID: "com.apple.MobileSMS",
        confidence: 0.94,
        wasInserted: true
    )
}

@Test func logPathIsGroupedByDate() {
    #expect(VaultLocator.dictationLogPath(for: referenceDate) == "dictation/2026-09-15.md")
}

@Test func headerCarriesFrontmatterForTheDay() {
    let header = DictationLogFormatter.header(for: referenceDate)
    #expect(header.hasPrefix("---\n"))
    #expect(header.contains("type: dictation"))
    #expect(header.contains("date: 2026-09-15"))
}

@Test func entryRecordsTimeAppAndText() {
    let entry = DictationLogFormatter.entry(for: take())
    #expect(entry.contains("## 15:42 · Messages"))
    #expect(entry.contains("On my way."))
}

@Test func uninsertedTakeIsMarkedSoItCanBeRecovered() {
    var uninserted = take()
    uninserted.wasInserted = false
    let entry = DictationLogFormatter.entry(for: uninserted)
    #expect(entry.contains("not inserted"))
}

@Test func writerCreatesTheFileWithAHeaderOnFirstAppend() async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }

    let writer = VaultWriter(root: root)
    try await writer.append(take())

    let file = root.appendingPathComponent("dictation/2026-09-15.md")
    let contents = try String(contentsOf: file, encoding: .utf8)
    #expect(contents.contains("type: dictation"))
    #expect(contents.contains("On my way."))
}

@Test func secondAppendOnTheSameDayDoesNotRepeatTheHeader() async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }

    let writer = VaultWriter(root: root)
    try await writer.append(take(text: "On my way."))
    try await writer.append(take(text: "Ship it on Friday."))

    let file = root.appendingPathComponent("dictation/2026-09-15.md")
    let contents = try String(contentsOf: file, encoding: .utf8)
    let headerCount = contents.components(separatedBy: "type: dictation").count - 1
    #expect(headerCount == 1)
    #expect(contents.contains("On my way."))
    #expect(contents.contains("Ship it on Friday."))
}
