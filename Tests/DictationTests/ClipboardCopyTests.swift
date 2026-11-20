import Foundation
import Testing
import MurmurCore
import SpeechCore
import TextInjection
import MurmurUI
@testable import Dictation

// Every take also lands on the clipboard. Murmur types by posting key presses, and with
// nothing focused those go nowhere while looking, to Murmur, exactly like success. The
// clipboard is where the words survive that, so a paste recovers them.

@MainActor
private final class SpyClipboard: Clipboarding {
    var copied: [String] = []
    func put(_ text: String) { copied.append(text) }
}

private final class Injector: TextInjector, @unchecked Sendable {
    var error: MurmurError?
    func inject(_ text: String, into context: InjectionContext) throws {
        if let error { throw error }
    }
}

private final class Recorder: DictationRecording, @unchecked Sendable {
    func start(onLevel: @escaping @Sendable (Float) -> Void) async throws {}
    func stop() async -> AudioSamples {
        AudioSamples(values: Array(repeating: 0.5, count: 16_000), sampleRate: 16_000)
    }
    var usedDegradedInput: Bool { false }
}

private final class Writer: DictationLogging, @unchecked Sendable {
    func append(_ take: DictationTake) async throws {}
}

@MainActor
private func take(
    _ words: String = "On my way.",
    role: String = "AXTextArea",
    blocked: Set<String> = [],
    injectorError: MurmurError? = nil,
    clipboard: SpyClipboard?
) async {
    let injector = Injector()
    injector.error = injectorError
    let controller = DictationController(
        transcriber: FakeTranscriber(text: words, confidence: 0.9),
        recorder: Recorder(),
        injector: injector,
        writer: Writer(),
        pill: nil,
        clipboard: clipboard,
        contextProvider: { InjectionContext(
            secureInputEnabled: false, focusedElementRole: role,
            frontmostBundleID: "com.apple.TextEdit", blockedBundleIDs: blocked) },
        appNameProvider: { "TextEdit" })
    await controller.handle(.beginHold)
    await controller.handle(.commit)
}

@MainActor
@Test func aTypedTakeIsAlsoOnTheClipboard() async {
    let clipboard = SpyClipboard()
    await take(clipboard: clipboard)
    #expect(clipboard.copied == ["On my way."])
}

@MainActor
@Test func aTakeTheInjectorCouldNotTypeIsOnTheClipboard() async {
    let clipboard = SpyClipboard()
    await take(injectorError: .injectionRefused(reason: "could not create keyboard events"),
               clipboard: clipboard)
    #expect(clipboard.copied == ["On my way."])
}

@MainActor
@Test func aTakeRefusedForABlockedAppIsOnTheClipboard() async {
    let clipboard = SpyClipboard()
    await take(blocked: ["com.apple.TextEdit"],
               injectorError: .injectionRefused(reason: "dictation is switched off for this app"),
               clipboard: clipboard)
    #expect(clipboard.copied == ["On my way."])
}

@MainActor
@Test func wordsSpokenAtAPasswordFieldNeverReachTheClipboard() async {
    // Clipboard managers keep history, so this would be a copy of a password on disk.
    // The pill's own copy button still offers them, which takes a deliberate click.
    let clipboard = SpyClipboard()
    await take("hunter2", role: "AXSecureTextField",
               injectorError: .injectionRefused(reason: "the focused field is a password field"),
               clipboard: clipboard)
    #expect(clipboard.copied.isEmpty)
}

@MainActor
@Test func aTakeThatHeardNothingLeavesTheClipboardAlone() async {
    let clipboard = SpyClipboard()
    await take("   ", clipboard: clipboard)
    #expect(clipboard.copied.isEmpty)
}

@MainActor
@Test func withNoClipboardDictationStillWorks() async {
    await take(clipboard: nil)
}

@MainActor
@Test func theSystemClipboardCanBeSwitchedOff() {
    var enabled = false
    var written: [String] = []
    let clipboard = SystemClipboard(isEnabled: { enabled }, write: { written.append($0) })
    clipboard.put("first")
    enabled = true
    clipboard.put("second")
    #expect(written == ["second"])
}
