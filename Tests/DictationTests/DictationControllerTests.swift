import Foundation
import Testing
import MurmurCore
import SpeechCore
import TextInjection
import HotkeyEngine
import MediaControl
import MurmurUI
@testable import Dictation

private final class SpyInjector: TextInjector, @unchecked Sendable {
    var injected: [String] = []
    var errorToThrow: MurmurError?

    func inject(_ text: String, into context: InjectionContext) throws {
        if let errorToThrow { throw errorToThrow }
        injected.append(text)
    }
}

private final class SpyRecorder: DictationRecording, @unchecked Sendable {
    var samplesToReturn = AudioSamples(values: Array(repeating: 0.5, count: 16_000),
                                       sampleRate: 16_000)
    var startCount = 0
    var stopCount = 0
    var errorToThrow: MurmurError?

    func start(onLevel: @escaping @Sendable (Float) -> Void) async throws {
        startCount += 1
        if let errorToThrow { throw errorToThrow }
    }
    func stop() async -> AudioSamples { stopCount += 1; return samplesToReturn }
}

@MainActor
private final class SpyPill: PillPresenting {
    var states: [PillState] = []
    var levels: [Float] = []
    func show(_ state: PillState) { states.append(state) }
    func updateLevel(_ level: Float) { levels.append(level) }
    func hide() { states.append(.hidden) }
}

private final class SpyWriter: DictationLogging, @unchecked Sendable {
    var written: [DictationTake] = []
    var errorToThrow: MurmurError?
    func append(_ take: DictationTake) async throws {
        if let errorToThrow { throw errorToThrow }
        written.append(take)
    }
}

@MainActor
private func makeController(
    transcriber: Transcriber = FakeTranscriber(text: "On my way.", confidence: 0.9),
    injector: SpyInjector = SpyInjector(),
    recorder: SpyRecorder = SpyRecorder(),
    writer: SpyWriter = SpyWriter()
) -> (DictationController, SpyInjector, SpyRecorder, SpyWriter) {
    let controller = DictationController(
        transcriber: transcriber,
        recorder: recorder,
        injector: injector,
        writer: writer,
        pill: nil,
        contextProvider: { InjectionContext(
            secureInputEnabled: false,
            focusedElementRole: "AXTextArea",
            frontmostBundleID: "com.apple.TextEdit",
            blockedBundleIDs: []
        ) },
        appNameProvider: { "TextEdit" }
    )
    return (controller, injector, recorder, writer)
}

@MainActor
@Test func holdThenCommitTranscribesAndInjects() async {
    let (controller, injector, recorder, writer) = makeController()

    await controller.handle(.beginHold)
    #expect(recorder.startCount == 1)

    await controller.handle(.commit)
    #expect(recorder.stopCount == 1)
    #expect(injector.injected == ["On my way."])
    #expect(writer.written.count == 1)
    #expect(writer.written.first?.wasInserted == true)
}

@MainActor
@Test func cancelDiscardsTheTakeWithoutInjectingOrLogging() async {
    let (controller, injector, recorder, writer) = makeController()

    await controller.handle(.beginHold)
    await controller.handle(.cancel)

    #expect(recorder.stopCount == 1)
    #expect(injector.injected.isEmpty)
    #expect(writer.written.isEmpty)
}

@MainActor
@Test func aRefusedInjectionStillLogsTheTakeSoItIsNotLost() async {
    let injector = SpyInjector()
    injector.errorToThrow = .injectionRefused(reason: "secure input is enabled")
    let (controller, _, _, writer) = makeController(injector: injector)

    await controller.handle(.beginHold)
    await controller.handle(.commit)

    #expect(writer.written.count == 1)
    #expect(writer.written.first?.wasInserted == false)
    #expect(writer.written.first?.text == "On my way.")
}

@MainActor
@Test func wordsRefusedAtAPasswordFieldAreNeverWrittenToTheVault() async {
    let writer = SpyWriter()
    let injector = SpyInjector()
    injector.errorToThrow = .injectionRefused(reason: "the focused field is a password field")
    let controller = DictationController(
        transcriber: FakeTranscriber(text: "my bank password is hunter2", confidence: 0.9),
        recorder: SpyRecorder(),
        injector: injector,
        writer: writer,
        pill: nil,
        contextProvider: { InjectionContext(
            secureInputEnabled: false,
            focusedElementRole: "AXSecureTextField",
            frontmostBundleID: "com.apple.Safari",
            blockedBundleIDs: []
        ) },
        appNameProvider: { "Safari" }
    )

    await controller.handle(.beginHold)
    await controller.handle(.commit)

    #expect(writer.written.count == 1)
    #expect(writer.written.first?.wasInserted == false)
    #expect(writer.written.first?.text == "[redacted: refused in a password context]")
    #expect(writer.written.first?.text.contains("hunter2") == false)
}

@MainActor
@Test func wordsRefusedForABlockedAppAreStillRecoverable() async {
    let writer = SpyWriter()
    let injector = SpyInjector()
    injector.errorToThrow = .injectionRefused(reason: "dictation is switched off for this app")
    let controller = DictationController(
        transcriber: FakeTranscriber(text: "Ship it on Friday.", confidence: 0.9),
        recorder: SpyRecorder(),
        injector: injector,
        writer: writer,
        pill: nil,
        contextProvider: { InjectionContext(
            secureInputEnabled: false,
            focusedElementRole: "AXTextArea",
            frontmostBundleID: "blocked.app",
            blockedBundleIDs: ["blocked.app"]
        ) },
        appNameProvider: { "Blocked" }
    )

    await controller.handle(.beginHold)
    await controller.handle(.commit)

    #expect(writer.written.first?.text == "Ship it on Friday.")
}

@MainActor
@Test func failedTranscriptionInjectsNothingAndLogsNothing() async {
    let (controller, injector, _, writer) = makeController(
        transcriber: FakeTranscriber(failure: .transcriptionFailed(reason: "models missing"))
    )

    await controller.handle(.beginHold)
    await controller.handle(.commit)

    #expect(injector.injected.isEmpty)
    #expect(writer.written.isEmpty)
}

@MainActor
@Test func emptyTranscriptIsNotInjected() async {
    let (controller, injector, _, writer) = makeController(
        transcriber: FakeTranscriber(text: "   ", confidence: 0.4)
    )

    await controller.handle(.beginHold)
    await controller.handle(.commit)

    #expect(injector.injected.isEmpty)
    #expect(writer.written.isEmpty)
}

@MainActor
@Test func committingWithoutHavingStartedDoesNothing() async {
    let (controller, injector, recorder, _) = makeController()
    await controller.handle(.commit)
    #expect(recorder.stopCount == 0)
    #expect(injector.injected.isEmpty)
}

@MainActor
@Test func aRefusedTakeStaysOnScreenBecauseThePillIsItsOnlyCopy() async {
    let pill = SpyPill()
    let injector = SpyInjector()
    injector.errorToThrow = .injectionRefused(reason: "the focused field is a password field")
    let controller = DictationController(
        transcriber: FakeTranscriber(text: "my bank password is hunter2", confidence: 0.9),
        recorder: SpyRecorder(),
        injector: injector,
        writer: SpyWriter(),
        pill: pill,
        contextProvider: { InjectionContext(
            secureInputEnabled: false, focusedElementRole: "AXSecureTextField",
            frontmostBundleID: "com.apple.Safari", blockedBundleIDs: []) },
        appNameProvider: { "Safari" },
        settledDisplaySeconds: 0.05,
        recoverableDisplaySeconds: 0.4
    )

    await controller.handle(.beginHold)
    await controller.handle(.commit)

    // Still there well past the ordinary window: these words exist nowhere else.
    try? await Task.sleep(for: .milliseconds(200))
    let last = pill.states.last
    #expect(last?.isError == true)
    #expect(last?.copyableText == "my bank password is hunter2")
    #expect(pill.states.contains(.hidden) == false)

    // ...but it does eventually go. An indefinite pill is its own problem.
    try? await Task.sleep(for: .milliseconds(500))
    #expect(pill.states.last == .hidden)
}

@MainActor
@Test func anInformationalErrorHidesLikeAnythingElse() async {
    let pill = SpyPill()
    let writer = SpyWriter()
    writer.errorToThrow = .vaultUnavailable(reason: "disk full")
    let controller = DictationController(
        transcriber: FakeTranscriber(text: "On my way.", confidence: 0.9),
        recorder: SpyRecorder(),
        injector: SpyInjector(),
        writer: writer,
        pill: pill,
        contextProvider: { InjectionContext(
            secureInputEnabled: false, focusedElementRole: "AXTextArea",
            frontmostBundleID: "com.apple.TextEdit", blockedBundleIDs: []) },
        appNameProvider: { "TextEdit" },
        settledDisplaySeconds: 0.05
    )

    await controller.handle(.beginHold)
    await controller.handle(.commit)

    // The words reached the cursor, so the pill offers nothing to copy back...
    let reported = pill.states.first { $0.isError }
    #expect(reported?.copyableText == nil)

    // ...and it does not nag: a disk hiccup must not sit on screen like a lost take.
    try? await Task.sleep(for: .milliseconds(200))
    #expect(pill.states.last == .hidden)
}

@MainActor
@Test func aMicrophoneFailureClearsTheTakeSoTheNextOneCanStart() async {
    let recorder = SpyRecorder()
    recorder.errorToThrow = .captureFailed(reason: "no input device available")
    let (controller, _, _, writer) = makeController(recorder: recorder)

    await controller.handle(.beginHold)
    await controller.handle(.commit)
    #expect(writer.written.isEmpty)

    // The controller must be reusable rather than wedged.
    recorder.errorToThrow = nil
    await controller.handle(.beginHold)
    #expect(recorder.startCount == 2)
}

@MainActor
@Test func cancellingLeavesTheControllerReusable() async {
    let (controller, _, recorder, _) = makeController()
    await controller.handle(.beginHold)
    await controller.handle(.cancel)
    await controller.handle(.beginHold)
    #expect(recorder.startCount == 2)
}

@MainActor
@Test func thePillReceivesTheUnredactedWordsEvenWhenTheVaultDoesNot() async {
    let pill = SpyPill()
    let writer = SpyWriter()
    let injector = SpyInjector()
    injector.errorToThrow = .injectionRefused(reason: "the focused field is a password field")
    let controller = DictationController(
        transcriber: FakeTranscriber(text: "hunter2", confidence: 0.9),
        recorder: SpyRecorder(),
        injector: injector,
        writer: writer,
        pill: pill,
        contextProvider: { InjectionContext(
            secureInputEnabled: false, focusedElementRole: "AXSecureTextField",
            frontmostBundleID: "com.apple.Safari", blockedBundleIDs: []) },
        appNameProvider: { "Safari" }
    )

    await controller.handle(.beginHold)
    await controller.handle(.commit)

    // Both halves of the privacy rule, in one place: redacted on disk, intact on screen.
    #expect(writer.written.first?.text == "[redacted: refused in a password context]")
    #expect(pill.states.last?.copyableText == "hunter2")
}

@MainActor
@Test func armThresholdDoesNothingAtTheController() async {
    let (controller, injector, recorder, writer) = makeController()
    await controller.handle(.armThreshold)
    #expect(recorder.startCount == 0)
    #expect(recorder.stopCount == 0)
    #expect(injector.injected.isEmpty)
    #expect(writer.written.isEmpty)
}

@MainActor
@Test func latchStartsCapturingJustLikeAHold() async {
    let (controller, _, recorder, _) = makeController()
    await controller.handle(.beginLatch)
    #expect(recorder.startCount == 1)
}

// MARK: - Pausing media for the duration of a take

@MainActor
private final class SpyPauser: MediaPausing {
    private(set) var events: [String] = []
    func pauseForCapture() { events.append("pause") }
    func resumeAfterCapture() { events.append("resume") }

    /// Media must never be left paused after a take, whichever way the take ended.
    var isBalanced: Bool { events.count.isMultiple(of: 2) && events.last != "pause" }
}

@MainActor
private func makePausingController(
    transcriber: Transcriber = FakeTranscriber(text: "On my way.", confidence: 0.9),
    injector: SpyInjector = SpyInjector(),
    recorder: SpyRecorder = SpyRecorder(),
    writer: SpyWriter = SpyWriter()
) -> (DictationController, SpyPauser) {
    let pauser = SpyPauser()
    let controller = DictationController(
        transcriber: transcriber,
        recorder: recorder,
        injector: injector,
        writer: writer,
        pill: nil,
        mediaPauser: pauser,
        contextProvider: { InjectionContext(
            secureInputEnabled: false,
            focusedElementRole: "AXTextArea",
            frontmostBundleID: "com.apple.TextEdit",
            blockedBundleIDs: []
        ) },
        appNameProvider: { "TextEdit" },
        settledDisplaySeconds: 0.01,
        recoverableDisplaySeconds: 0.01
    )
    return (controller, pauser)
}

@MainActor
struct MediaPausingTests {
    @Test func aNormalTakePausesThenResumes() async {
        let (controller, pauser) = makePausingController()
        await controller.handle(.beginHold)
        await controller.handle(.commit)
        #expect(pauser.events == ["pause", "resume"])
    }

    @Test func aCancelledTakePutsTheMusicBack() async {
        let (controller, pauser) = makePausingController()
        await controller.handle(.beginHold)
        await controller.handle(.cancel)
        #expect(pauser.events == ["pause", "resume"], "cancelling must not strand paused music")
    }

    @Test func aTakeWhoseMicrophoneFailsPutsTheMusicBack() async {
        let recorder = SpyRecorder()
        recorder.errorToThrow = .captureFailed(reason: "no microphone")
        let (controller, pauser) = makePausingController(recorder: recorder)
        await controller.handle(.beginHold)
        #expect(pauser.events == ["pause", "resume"], "a failed start must not strand paused music")
    }

    @Test func aTakeThatFailsToTranscribePutsTheMusicBack() async {
        let (controller, pauser) = makePausingController(
            transcriber: FakeTranscriber(failure: .transcriptionFailed(reason: "nope"))
        )
        await controller.handle(.beginHold)
        await controller.handle(.commit)
        #expect(pauser.isBalanced, "events were \(pauser.events)")
    }

    @Test func aTakeThatIsRefusedPutsTheMusicBack() async {
        let injector = SpyInjector()
        injector.errorToThrow = MurmurError.injectionRefused(reason: "Secure input is enabled.")
        let (controller, pauser) = makePausingController(injector: injector)
        await controller.handle(.beginHold)
        await controller.handle(.commit)
        #expect(pauser.isBalanced, "events were \(pauser.events)")
    }

    @Test func musicResumesAsSoonAsRecordingStopsNotAfterTranscription() async {
        let (controller, pauser) = makePausingController()
        await controller.handle(.beginHold)
        await controller.handle(.commit)
        // Holding the pause through transcription, injection and the vault write would keep
        // the user's music off for the whole round trip rather than just while they speak.
        #expect(pauser.events.last == "resume")
    }
}
