import Foundation
import MurmurCore
import Testing
@testable import Vault

struct RawTextRenderingTests {
    private func take(text: String, rawText: String?) -> DictationTake {
        DictationTake(
            startedAt: Date(timeIntervalSince1970: 0),
            text: text,
            rawText: rawText,
            appName: "TextEdit",
            appBundleID: "com.apple.TextEdit",
            confidence: 0.9,
            wasInserted: true
        )
    }

    @Test func itRendersOnlyTheRefinedTextWhenNothingChanged() {
        let entry = DictationLogFormatter.entry(for: take(text: "Ship Murmur.", rawText: nil))
        #expect(entry.contains("Ship Murmur."))
        #expect(!entry.contains("heard:"))
    }

    /// Seeing what the model actually heard is the point of keeping the raw text.
    @Test func itRendersWhatWasHeardWhenRefinementChangedTheText() {
        let entry = DictationLogFormatter.entry(
            for: take(text: "Ship Murmur.", rawText: "um ship murmur."))
        #expect(entry.contains("Ship Murmur."))
        #expect(entry.contains("um ship murmur."))
        #expect(entry.contains("heard:"))
    }

    /// The hole this must not reopen. Plan 1 redacts a take refused at a password field, and
    /// a rawText carrying the spoken words would put the password straight back into a
    /// Markdown file that Obsidian indexes and Git tracks.
    @Test func aRedactedTakeNeverRendersSpokenWordsInEitherField() {
        let redacted = take(text: "[redacted: refused in a password context]", rawText: nil)
        let entry = DictationLogFormatter.entry(for: redacted)
        #expect(!entry.lowercased().contains("hunter2"))
        #expect(entry.contains("[redacted"))
    }
}
