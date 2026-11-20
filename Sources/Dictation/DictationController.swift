import AppKit
import AudioCapture
import Foundation
import HotkeyEngine
import MediaControl
import MurmurCore
import MurmurUI
import Refinery
import SpeechCore
import TextInjection
import Vault

public protocol DictationRecording: Sendable {
    func start(onLevel: @escaping @Sendable (Float) -> Void) async throws
    func stop() async -> AudioSamples
    var usedDegradedInput: Bool { get async }
}

public protocol DictationLogging: Sendable {
    func append(_ take: DictationTake) async throws
}

extension MicRecorder: DictationRecording {}
extension VaultWriter: DictationLogging {}

@MainActor
public final class DictationController {
    private let transcriber: Transcriber
    private let recorder: DictationRecording
    private let injector: TextInjector
    private let writer: DictationLogging
    private let pill: (any PillPresenting)?
    /// Where every take is also put, so it can be pasted when typing it went nowhere.
    private let clipboard: (any Clipboarding)?
    private let refinery: Refinery?
    /// Optional model pass over the refined text. Nil leaves dictation deterministic.
    private let tidier: TextTidying?
    private let mediaPauser: (any MediaPausing)?
    private let contextProvider: @Sendable () -> InjectionContext
    private let appNameProvider: @Sendable () -> String
    private let settledDisplaySeconds: TimeInterval
    private let recoverableDisplaySeconds: TimeInterval

    private var captureStartedAt: Date?
    /// The microphone is open in anticipation of a hold, before it is known to be one.
    ///
    /// Opening it takes about 575ms, most of that inside `engine.start()`, while the hold
    /// threshold that decides whether this is dictation at all is 250ms. Waiting for the
    /// second before beginning the first makes the two costs add up. Doing them at once
    /// hides the shorter inside the longer, and the audio captured during the wait is kept
    /// rather than discarded, so the first word is not clipped either.
    private var prerolling = false
    /// When audio actually started flowing, which is earlier than the take is confirmed.
    private var audioStartedAt: Date?
    private var hideTask: Task<Void, Never>?

    public init(
        transcriber: Transcriber,
        recorder: DictationRecording,
        injector: TextInjector,
        writer: DictationLogging,
        pill: (any PillPresenting)?,
        clipboard: (any Clipboarding)? = nil,
        refinery: Refinery? = nil,
        tidier: TextTidying? = nil,
        mediaPauser: (any MediaPausing)? = nil,
        contextProvider: @escaping @Sendable () -> InjectionContext,
        appNameProvider: @escaping @Sendable () -> String,
        settledDisplaySeconds: TimeInterval = 2.5,
        recoverableDisplaySeconds: TimeInterval = 30
    ) {
        self.transcriber = transcriber
        self.recorder = recorder
        self.injector = injector
        self.writer = writer
        self.pill = pill
        self.clipboard = clipboard
        self.refinery = refinery
        self.tidier = tidier
        self.mediaPauser = mediaPauser
        self.contextProvider = contextProvider
        self.appNameProvider = appNameProvider
        self.settledDisplaySeconds = settledDisplaySeconds
        self.recoverableDisplaySeconds = recoverableDisplaySeconds
    }

    public func handle(_ action: HotkeyAction) async {
        switch action {
        case .beginHold:  await beginCapture(state: .listening)
        case .beginLatch: await beginCapture(state: .latched)
        case .commit:     await commitCapture()
        case .cancel:     await cancelCapture()
        case .none:       break
        case .armThreshold: await beginPreroll()
        case .abandon:      await discardPreroll()
        }
    }

    /// Opens the microphone while the hold threshold is still running.
    ///
    /// Failure here is not reported. Nothing has been asked for yet, and `beginCapture`
    /// will try again and surface the problem properly if it also fails.
    private func beginPreroll() async {
        guard captureStartedAt == nil, !prerolling else { return }
        // Before the microphone opens, which is the whole point of asking here. Opening an
        // input brings up processes that CoreAudio then reports as sending output, and the
        // pauser reading that as media pressed play on a silent Mac.
        mediaPauser?.noteWhatIsPlaying()
        prerolling = true
        audioStartedAt = Date()
        do {
            let pill = self.pill
            try await recorder.start { level in
                Task { @MainActor in pill?.updateLevel(level) }
            }
        } catch {
            prerolling = false
            audioStartedAt = nil
        }
    }

    /// The press turned out to be a tap, a chord, or escaped.
    ///
    /// Without this the microphone opened by a pre-roll would stay open forever, because
    /// the state machine returns silently to idle on all three.
    private func discardPreroll() async {
        guard prerolling, captureStartedAt == nil else { return }
        prerolling = false
        audioStartedAt = nil
        _ = await recorder.stop()
    }

    private func beginCapture(state: PillState) async {
        guard captureStartedAt == nil else { return }
        hideTask?.cancel()
        // Dated from when audio began, not from when the hold was confirmed, so the take
        // covers what was actually recorded and its duration is the length of the audio.
        captureStartedAt = audioStartedAt ?? Date()
        pill?.show(state)
        Log.event("take.begin", ["prerolled": "\(prerolling)"])
        // Before the recorder opens the input, not after. Asking what is playing while our
        // own capture is running invites the microphone into the answer, and the music
        // should stop as the user starts speaking rather than a beat later.
        mediaPauser?.pauseForCapture()

        // Already running from the pre-roll, and restarting would throw away the audio
        // recorded during the wait along with the first word in it.
        if prerolling {
            prerolling = false
            return
        }

        audioStartedAt = Date()
        do {
            let pill = self.pill
            try await recorder.start { level in
                Task { @MainActor in pill?.updateLevel(level) }
            }
        } catch {
            captureStartedAt = nil
            audioStartedAt = nil
            // No device was opened, so no Bluetooth route switched and there is nothing
            // to wait for.
            mediaPauser?.resumeAfterCapture(routeNeedsRecovery: false)
            await settle(.error(message: "Could not start the microphone.", text: nil))
        }
    }

    private func cancelCapture() async {
        guard captureStartedAt != nil else { return }
        // Cleared before the await, not after. `handle` is invoked from an independent Task
        // per hotkey event and is reentrant, so a press arriving during the drain would
        // otherwise see a take still in progress and be silently dropped.
        captureStartedAt = nil
        audioStartedAt = nil
        _ = await recorder.stop()
        mediaPauser?.resumeAfterCapture(routeNeedsRecovery: await recorder.usedDegradedInput)
        pill?.show(.hidden)
    }

    private func commitCapture() async {
        guard let startedAt = captureStartedAt else { return }
        captureStartedAt = nil
        audioStartedAt = nil

        let samples = await recorder.stop()
        Log.event("take.captured", [
            "seconds": String(format: "%.1f", Date().timeIntervalSince(startedAt)),
        ])
        // Resumed here rather than at the end of the take: the user has stopped speaking,
        // so there is no reason to hold their music through transcription, injection and
        // the vault write. Every path below this line returns without touching it again.
        mediaPauser?.resumeAfterCapture(routeNeedsRecovery: await recorder.usedDegradedInput)
        pill?.show(.transcribing)

        let startedTranscribing = Date()
        let transcription: Transcription
        do {
            transcription = try await transcriber.transcribe(samples)
        } catch let error as MurmurError {
            // Transcription failed, so there are no words to hand back.
            await settle(.error(message: error.reason, text: nil))
            return
        } catch {
            await settle(.error(message: error.localizedDescription, text: nil))
            return
        }

        let transcribed = transcription.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // How long the words took, and how much audio they came from. Phase 1 of the
        // dictation plan is a latency change, and this is the number it has to beat;
        // until now the only timed stage was the one that runs after it.
        Log.event("take.transcribed", [
            "words": "\(transcribed.split(separator: " ").count)",
            "confidence": String(format: "%.2f", transcription.confidence),
            "ms": "\(Int(Date().timeIntervalSince(startedTranscribing) * 1000))",
            "audioMs": "\(Int(samples.duration * 1000))",
        ])

        // The context is read here, before any refinement or tidying, for two reasons.
        // A model pass takes a second or more, and sampling the frontmost app after it
        // would ask where the user is now rather than where they were speaking. And a
        // take refused at a password field must not be handed to a language model: that
        // would be a worse leak than the vault write the guard already prevents.
        let context = contextProvider()

        // Words refused for a security reason must never reach the vault. Murmur
        // declining to type into a password box and then writing the same words to a
        // Markdown file that Obsidian indexes and Git tracks would defeat the guard
        // entirely. Benign refusals keep their text, because recovering a sentence the
        // injector could not deliver is the whole point of logging refused takes.
        let refusal: InjectionRefusal?
        if case .refuse(let r) = InjectionGuard.decide(context) { refusal = r } else { refusal = nil }

        let isSecurityRefusal = (refusal?.isSecurityContext == true)

        // Refinement happens before the guard's text is used, so the text sent to the
        // cursor and the text written to the vault are the same string.
        let refined = refinery?.refine(transcribed) ?? transcribed
        if refined != transcribed {
            Log.event("take.refined", ["changed": "\(edits(from: transcribed, to: refined))"])
        }
        var text = refined
        if !isSecurityRefusal, let tidier {
            pill?.show(.transcribing)
            let startedTidying = Date()
            let outcome = await tidier.tidy(refined)
            text = outcome.text ?? refined
            // The outcome by name, not whether the text changed. That older line could
            // not tell a model correctly returning a clean sentence from one whose answer
            // was thrown out, so what this stage is worth could not be read off the log.
            Log.event("take.tidied", [
                "ms": "\(Int(Date().timeIntervalSince(startedTidying) * 1000))",
                "outcome": outcome.name,
            ])
        }
        let rawText = (text == transcribed) ? nil : transcribed
        guard !text.isEmpty else {
            pill?.show(.hidden)
            return
        }
        var take: DictationTake
        if isSecurityRefusal {
            // The factory takes no text, so the spoken words cannot reach the vault
            // through it. Writing the placeholder by hand here would put a second copy
            // of that string in the codebase, and the invariant in DictationTake's
            // initialiser fires on equality with the constant: drift by one character
            // and the guard silently stops working.
            take = DictationTake.redacted(
                startedAt: startedAt,
                appName: appNameProvider(),
                appBundleID: context.frontmostBundleID,
                confidence: transcription.confidence
            )
        } else {
            take = DictationTake(
                startedAt: startedAt,
                text: text,
                rawText: rawText,
                appName: appNameProvider(),
                appBundleID: context.frontmostBundleID,
                confidence: transcription.confidence,
                duration: Date().timeIntervalSince(startedAt)
            )
        }

        // On the clipboard as well as typed, because typing cannot tell when it went
        // nowhere: with no field focused the key presses are posted, nothing receives them,
        // and the take looks delivered. Never for a password field, though. Clipboard
        // managers keep a history, so that would be a copy of a password written to disk;
        // the pill still offers those words behind a deliberate click.
        if !isSecurityRefusal {
            clipboard?.put(text)
        }

        var failureMessage: String?
        do {
            try injector.inject(text, into: context)
            take.wasInserted = true
        } catch let error as MurmurError {
            failureMessage = error.reason
        } catch {
            failureMessage = error.localizedDescription
        }

        // A failed vault write is not silent. Murmur's promise is that every take becomes a
        // file you keep, so losing one is worth telling the user about even when the words
        // themselves reached the cursor.
        var vaultFailed = false
        do {
            try await writer.append(take)
            Log.event("take.saved", ["inserted": "\(take.wasInserted)"])
        } catch {
            vaultFailed = true
            // The vault is the product's promise. A take that never reached it, with no
            // line anywhere saying so, is how a folder of dictation history turns out to
            // be empty weeks later.
            Log.failure("take.save.failed", ["error": error.localizedDescription])
        }

        // The pill carries the real words even on a security refusal, while the vault above
        // carries the redaction. They differ on purpose: the clipboard is transient and
        // user-initiated, so offering the take back for a manual paste is useful; a Markdown
        // file that Obsidian indexes and Git tracks is neither.
        if let failureMessage {
            await settle(.error(message: failureMessage, text: text))
        } else if vaultFailed {
            // No text payload: the words reached the cursor, so there is nothing for the
            // user to copy back. This pill is informational and auto-hides.
            await settle(.error(message: "Typed, but not saved to your vault.", text: nil))
        } else {
            await settle(.settled(text: text))
        }
    }

    private func settle(_ state: PillState) async {
        pill?.show(state)
        hideTask?.cancel()

        // How long a pill stays depends on whether it holds the only copy of the words.
        //
        // A take refused at a password field is stored in the vault as a redaction, so the
        // pill is the only place those words still exist. It gets a long window, enough to
        // notice and copy. An earlier version never hid these at all, which protected the
        // words but left the pill sitting there indefinitely. Everything else, including an
        // informational error whose words did reach the cursor, hides quickly.
        let holdsOnlyCopy = state.isError && state.copyableText != nil
        let seconds = holdsOnlyCopy ? recoverableDisplaySeconds : settledDisplaySeconds
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.pill?.show(.hidden)
        }
    }
    /// How many words a pass changed, for the log.
    ///
    /// A count rather than the words themselves. The log is a plain file that sits around
    /// for weeks, and what someone dictates is the most private thing this app touches.
    private func edits(from before: String, to after: String) -> Int {
        let old = before.split(separator: " ")
        let new = after.split(separator: " ")
        return zip(old, new).filter { $0 != $1 }.count + abs(old.count - new.count)
    }

}
