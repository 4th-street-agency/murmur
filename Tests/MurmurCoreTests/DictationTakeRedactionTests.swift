import Foundation
import Testing
@testable import MurmurCore

/// The redacted take is the vault's half of Murmur's password guard.
///
/// Murmur refuses to type into a password field. Writing those same words to a plaintext
/// Markdown file that Obsidian indexes and Git tracks would defeat that entirely, and
/// `rawText` carries the unrefined transcript, so it is precisely where a spoken password
/// would survive.
struct DictationTakeRedactionTests {
    private func redacted() -> DictationTake {
        DictationTake.redacted(
            startedAt: Date(timeIntervalSince1970: 0),
            appName: "Passwords",
            appBundleID: "com.apple.Passwords",
            confidence: 0.9
        )
    }

    @Test func aRedactedTakeCarriesNoSpokenWordsInEitherField() {
        let take = redacted()
        #expect(take.text == DictationTake.redactionPlaceholder)
        #expect(take.rawText == nil, "rawText is where a spoken password would survive")
    }

    @Test func aRedactedTakeIsNeverMarkedAsInserted() {
        #expect(redacted().wasInserted == false, "a security refusal typed nothing")
    }

    /// The factory takes no text parameter at all, so there is no way to hand it the words
    /// and have them survive. This test documents that the placeholder is what lands.
    @Test func theRedactionPlaceholderNamesTheReason() {
        #expect(DictationTake.redactionPlaceholder.contains("redacted"))
        #expect(DictationTake.redactionPlaceholder.contains("password"))
    }
}
