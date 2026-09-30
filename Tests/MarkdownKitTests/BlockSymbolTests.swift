#if os(macOS)
import AppKit
import Testing

@testable import MarkdownKit

/// Every block's symbol is a symbol that exists.
///
/// A name that does not resolve draws nothing at all, so the chip for it comes out as a
/// word with a gap beside it and nothing errors. `link.badge.minus` reads perfectly well
/// and is not a symbol, which is how this test came to exist.
///
/// Checked with AppKit because that is what the tests can run. The catalogue is shared, so
/// a name missing here is missing on the phone too, which is where these are drawn.
@Test func everyBlockSymbolResolves() {
    for block in MarkdownBlock.all {
        #expect(
            NSImage(systemSymbolName: block.symbol, accessibilityDescription: nil) != nil,
            "\(block.short) uses \(block.symbol)")
    }
}
#endif
