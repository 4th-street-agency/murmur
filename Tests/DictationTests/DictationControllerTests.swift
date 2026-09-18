import Foundation
import Testing
import MurmurCore
import SpeechCore
import TextInjection
import HotkeyEngine
import MediaControl
import MurmurUI
import Refinery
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
    var usedDegradedInputValue = false
    var usedDegradedInput: Bool { usedDegradedInputValue }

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
    #expect(writer.written.first?.text == DictationTake.redactionPlaceholder)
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
    #expect(writer.written.first?.text == DictationTake.redactionPlaceholder)
    #expect(pill.states.last?.copyableText == "hunter2")
}

@MainActor
@Test func armThresholdOpensTheMicrophoneBeforeTheHoldIsConfirmed() async {
    let (controller, _, recorder, _) = makeController()
    await controller.handle(.armThreshold)
    // Opening the microphone costs about 575ms and the hold threshold is 250ms. Waiting
    // for the second before starting the first makes them add up.
    #expect(recorder.startCount == 1)

    await controller.handle(.beginHold)
    // Confirming the hold must not restart it: that would throw away the audio recorded
    // during the wait, and the first word with it.
    #expect(recorder.startCount == 1)
}

/// A press that turns out to be a tap, a chord, or an escape leaves a microphone open
/// unless something closes it. The state machine used to return silently in all three
/// cases, which is why it now says `.abandon` instead.
@MainActor
@Test func abandoningAPendingPressClosesTheMicrophone() async {
    let (controller, _, recorder, _) = makeController()
    await controller.handle(.armThreshold)
    #expect(recorder.startCount == 1)

    await controller.handle(.abandon)
    #expect(recorder.stopCount == 1)

    // And nothing was written: the words were never asked for.
    await controller.handle(.abandon)
    #expect(recorder.stopCount == 1)
}

@MainActor
@Test func aTakeStartedFromAPrerollStillCommitsNormally() async {
    let (controller, injector, recorder, writer) = makeController()
    await controller.handle(.armThreshold)
    await controller.handle(.beginHold)
    await controller.handle(.commit)
    #expect(recorder.startCount == 1)
    #expect(injector.injected == ["On my way."])
    #expect(writer.written.count == 1)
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
    /// The flag each `resumeAfterCapture` call was made with, in call order, alongside
    /// `events` rather than folded into it, so existing `events == [...]` assertions
    /// keep working unchanged.
    private(set) var resumeRouteNeedsRecovery: [Bool] = []
    func pauseForCapture() { events.append("pause") }
    func resumeAfterCapture(routeNeedsRecovery: Bool) {
        events.append("resume")
        resumeRouteNeedsRecovery.append(routeNeedsRecovery)
    }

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

    /// No device was opened on this path, so no Bluetooth route switched. The flag on the
    /// recorder is deliberately set true here, to prove the controller does not read it on
    /// this path rather than only happening to pass false because nothing else set it.
    @Test func aFailedStartResumesWithoutClaimingTheRouteNeedsRecovery() async {
        let recorder = SpyRecorder()
        recorder.errorToThrow = .captureFailed(reason: "no microphone")
        recorder.usedDegradedInputValue = true
        let (controller, pauser) = makePausingController(recorder: recorder)
        await controller.handle(.beginHold)
        #expect(pauser.resumeRouteNeedsRecovery == [false],
                "no device was opened, so there is nothing to wait for")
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

// MARK: - Refinement

@MainActor
private func makeRefiningController(
    transcriber: Transcriber,
    injector: SpyInjector = SpyInjector(),
    writer: SpyWriter = SpyWriter()
) -> (DictationController, SpyInjector, SpyWriter) {
    let refinery = Refinery(settings: RefinerySettings(
        vocabulary: [VocabularyEntry(spoken: "murmur", written: "Murmur")]
    ))
    let controller = DictationController(
        transcriber: transcriber,
        recorder: SpyRecorder(),
        injector: injector,
        writer: writer,
        pill: nil,
        refinery: refinery,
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
    return (controller, injector, writer)
}

@MainActor
struct RefinementIntegrationTests {
    @Test func theTextTypedAtTheCursorIsRefined() async {
        // Capitalised, like every other fixture in this file: Parakeet capitalises sentence
        // starts, and FillerRule only restores capitalisation that was there to begin with
        // (see FillerRuleTests.itRestoresCapitalisationItRemoved). An all-lowercase fixture
        // here would fail on that documented behaviour, not on anything this test means to
        // check.
        let (controller, injector, _) = makeRefiningController(
            transcriber: FakeTranscriber(text: "Um ship murmur today", confidence: 0.9))
        await controller.handle(.beginHold)
        await controller.handle(.commit)
        #expect(injector.injected == ["Ship Murmur today"])
    }

    /// The vault and the cursor must agree. A vault that records different words than were
    /// typed is worse than no vault.
    @Test func theVaultRecordsTheSameTextThatWasTyped() async {
        let (controller, injector, writer) = makeRefiningController(
            transcriber: FakeTranscriber(text: "um ship murmur today", confidence: 0.9))
        await controller.handle(.beginHold)
        await controller.handle(.commit)
        #expect(writer.written.first?.text == injector.injected.first)
    }

    @Test func theVaultKeepsWhatWasHeardWhenRefinementChangedIt() async {
        let (controller, _, writer) = makeRefiningController(
            transcriber: FakeTranscriber(text: "um ship murmur today", confidence: 0.9))
        await controller.handle(.beginHold)
        await controller.handle(.commit)
        #expect(writer.written.first?.rawText == "um ship murmur today")
    }

    @Test func itStoresNoRawTextWhenRefinementChangedNothing() async {
        let (controller, _, writer) = makeRefiningController(
            transcriber: FakeTranscriber(text: "Ship Murmur today", confidence: 0.9))
        await controller.handle(.beginHold)
        await controller.handle(.commit)
        #expect(writer.written.first?.rawText == nil)
    }

    /// Refinement must not resurrect words the security guard redacted.
    @Test func aRefusedTakeInAPasswordContextStillRedactsBothFields() async {
        let refinery = Refinery(settings: RefinerySettings())
        let writer = SpyWriter()
        let controller = DictationController(
            // Contains a filler, so refinement genuinely changes the text and rawText is
            // non-nil. With an unchanged transcript rawText would be nil anyway and the
            // mutation in step 6 could not fail.
            transcriber: FakeTranscriber(text: "um hunter two is my password", confidence: 0.9),
            recorder: SpyRecorder(),
            injector: SpyInjector(),
            writer: writer,
            pill: nil,
            refinery: refinery,
            contextProvider: { InjectionContext(
                secureInputEnabled: true,
                focusedElementRole: "AXSecureTextField",
                frontmostBundleID: "com.apple.Passwords",
                blockedBundleIDs: []
            ) },
            appNameProvider: { "Passwords" },
            settledDisplaySeconds: 0.01,
            recoverableDisplaySeconds: 0.01
        )
        await controller.handle(.beginHold)
        await controller.handle(.commit)
        let take = writer.written.first
        #expect(take?.text.contains("redacted") == true)
        #expect(take?.rawText == nil, "the raw text must never carry a spoken password")
    }

    @Test func aControllerWithNoRefineryTypesTheTranscriptUnchanged() async {
        let injector = SpyInjector()
        let (controller, _, _, _) = makeController(
            transcriber: FakeTranscriber(text: "um ship murmur today", confidence: 0.9),
            injector: injector
        )
        await controller.handle(.beginHold)
        await controller.handle(.commit)
        #expect(injector.injected == ["um ship murmur today"])
    }
}
