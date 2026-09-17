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

    /// Measured, not assumed: the blockquote marker is only prepended to the interpolated
    /// string once, so it prefixes the first line of a multi-line rawText and nothing else.
    /// A second line lands as a bare line with no `>` of its own. This is not a claim that
    /// the rendering is right, only a pin on what it actually does today.
    @Test func multiLineRawTextOnlyPrefixesTheFirstLineWithTheBlockquoteMarker() {
        let entry = DictationLogFormatter.entry(
            for: take(text: "Ship Murmur.", rawText: "line one\nline two"))
        #expect(entry.contains("> heard: line one"))
        #expect(entry.contains("\nline two"))
        #expect(!entry.contains("> line two"))
    }
}
