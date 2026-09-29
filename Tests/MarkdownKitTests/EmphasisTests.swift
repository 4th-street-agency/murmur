#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Foundation
import Testing
@testable import MarkdownKit

@MainActor private var base: PlatformFont { .systemFont(ofSize: 14) }

@MainActor
private func styled(_ text: String) -> NSTextStorage {
    let storage = NSTextStorage(string: text)
    MarkdownStyler.apply(to: storage, baseFont: base)
    return storage
}

@MainActor
private func traits(_ storage: NSTextStorage, at index: Int) -> (bold: Bool, italic: Bool) {
    guard let font = storage.attribute(.font, at: index, effectiveRange: nil) as? PlatformFont
    else { return (false, false) }
    #if canImport(AppKit)
    let symbolic = font.fontDescriptor.symbolicTraits
    return (symbolic.contains(.bold), symbolic.contains(.italic))
    #else
    let symbolic = font.fontDescriptor.symbolicTraits
    return (symbolic.contains(.traitBold), symbolic.contains(.traitItalic))
    #endif
}

// MARK: - Rendering

@MainActor @Test func boldRendersBoldAndNotItalic() {
    let where_ = ("say **this** loudly" as NSString).range(of: "this")
    let found = traits(styled("say **this** loudly"), at: where_.location)
    #expect(found.bold)
    #expect(!found.italic)
}

@MainActor @Test func asterisksRenderItalic() {
    let where_ = ("say *this* softly" as NSString).range(of: "this")
    let found = traits(styled("say *this* softly"), at: where_.location)
    #expect(found.italic)
    #expect(!found.bold)
}

@MainActor @Test func underscoresRenderItalicToo() {
    let where_ = ("say _this_ softly" as NSString).range(of: "this")
    #expect(traits(styled("say _this_ softly"), at: where_.location).italic)
}

@MainActor @Test func threeAsterisksRenderBoth() {
    let where_ = ("say ***this*** now" as NSString).range(of: "this")
    let found = traits(styled("say ***this*** now"), at: where_.location)
    #expect(found.bold)
    #expect(found.italic)
}

@MainActor @Test func theInnerAsteriskOfABoldPairIsNotTakenForItalic() {
    // Matching italic first would take one asterisk of "**bold**" and leave the rest
    // looking like a typo.
    let text = "this is **bold** here"
    let where_ = (text as NSString).range(of: "bold")
    let found = traits(styled(text), at: where_.location)
    #expect(found.bold)
    #expect(!found.italic)
}

@MainActor @Test func ordinaryTextIsNeither() {
    let found = traits(styled("nothing special here"), at: 4)
    #expect(!found.bold)
    #expect(!found.italic)
}

@MainActor @Test func anUnclosedMarkerEmphasisesNothing() {
    // Half-typed emphasis means "nothing yet", which is what failing to match gives.
    let found = traits(styled("half *way through"), at: 8)
    #expect(!found.italic)
}

// MARK: - The keyboard shortcut

private func emphasising(_ marker: String, _ text: String, _ selection: NSRange) -> String? {
    guard let edit = MarkdownEditing.emphasising(marker, in: text, selection: selection)
    else { return nil }
    return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
}

@Test func wrappingASelectionInBold() {
    let text = "say this loudly"
    #expect(emphasising("**", text, (text as NSString).range(of: "this")) == "say **this** loudly")
}

@Test func wrappingASelectionInItalic() {
    let text = "say this softly"
    #expect(emphasising("*", text, (text as NSString).range(of: "this")) == "say *this* softly")
}

@Test func pressingItAgainTakesTheEmphasisOff() {
    // The toggle. Without it a second press nests the marks and the text goes wrong.
    let text = "say **this** loudly"
    #expect(emphasising("**", text, (text as NSString).range(of: "**this**")) == "say this loudly")
}

@Test func itAlsoComesOffWhenTheMarksAreJustOutsideTheSelection() {
    // What a second press looks like when the selection survived the first one, which is
    // the selection the editor leaves behind.
    let text = "say **this** loudly"
    #expect(emphasising("**", text, (text as NSString).range(of: "this")) == "say this loudly")
}

@Test func withNothingSelectedItWritesThePairAndSitsBetweenThem() {
    let edit = MarkdownEditing.emphasising("**", in: "say  loudly", selection: NSRange(location: 4, length: 0))
    #expect(edit?.replacement == "****")
    #expect(edit?.caret == 6)
}

@Test func theCaretEndsAfterTheClosingMarks() {
    let text = "say this loudly"
    let selection = (text as NSString).range(of: "this")
    let edit = MarkdownEditing.emphasising("**", in: text, selection: selection)
    // "say **this**" is twelve characters.
    #expect(edit?.caret == 12)
}

@Test func aSelectionOutsideTheTextIsRefused() {
    #expect(MarkdownEditing.emphasising("**", in: "short", selection: NSRange(location: 3, length: 99)) == nil)
}

@MainActor @Test func whatTheShortcutWritesIsWhatTheStylerRendersBold() {
    // The two halves have to agree, or the shortcut writes marks the editor ignores.
    let text = "say this loudly"
    let after = emphasising("**", text, (text as NSString).range(of: "this"))!
    let where_ = (after as NSString).range(of: "this")
    #expect(traits(styled(after), at: where_.location).bold)
}

@MainActor @Test func whatTheShortcutWritesIsWhatTheStylerRendersItalic() {
    let text = "say this softly"
    let after = emphasising("*", text, (text as NSString).range(of: "this"))!
    let where_ = (after as NSString).range(of: "this")
    #expect(traits(styled(after), at: where_.location).italic)
}
