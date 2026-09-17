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
}
