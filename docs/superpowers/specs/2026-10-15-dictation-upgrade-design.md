# Dictation: audit and upgrade plan

15 October 2026. Goal: close the gap with Wispr Flow while staying fully on-device, which
is the constraint chosen for this work. The privacy claim in Settings and onboarding stays
exactly as written.

Everything numbered below is measured from `~/Library/Logs/Murmur/murmur.log`, 27 takes.
Where a number is not measured, it says so.

## What the pipeline does now

Hold the key, release it, and the take runs through four stages in order:

1. `ParakeetTranscriber` transcribes the whole buffer, after recording stops.
2. `Refinery` applies deterministic rules: fillers, snippets, spoken punctuation,
   vocabulary, tidy spacing, capitalisation.
3. `FoundationModelsTidier` sends the text to Apple's on-device model.
4. `InjectionGuard` decides whether the words may be typed, and the take is written to the
   vault.

## What the measurements say

```
takes               27
words per take      median 37, p90 132, max 377
transcription       confidence median 0.97, 3 takes below 0.80
refinery changed    2 of 27
tidy latency        median 1655ms, p90 2647ms, max 2671ms
tidy hit ceiling    9 of 27 (33%) waited the full 2500ms budget
tidy changed text   3 of 27 (11%)
```

Three things follow from that.

**The model pass is the whole latency story.** Every take waits a median 1.65 seconds for
it, and a third of takes wait the full budget and then throw the answer away, because
`withTimeout` throws and the caller falls back to the untidied text. Nothing else in the
pipeline is close to this.

**Its benefit is unmeasured, not small.** `take.tidied` logs `kept` as `text != refined`,
which is true only when the model changed something. A model that correctly returns a
clean sentence unchanged and a model whose answer the guard threw out both log
`kept=false`. So 11% is not a rejection rate and must not be read as one. Fixing that
logging is a prerequisite for deciding this stage's future, not a nicety.

**The deterministic rules almost never fire.** Two takes in 27. That is worth knowing
before anyone invests in more rules.

## The defect that prompted this

Dictating a sentence that mentions a tool or an action appends a refusal to the note:

> I cannot fulfill this request. I am a foundation model developed by Apple, built into
> Apple Intelligence. I cannot access external tools like Google Keyword Planner.

Two causes, both in `Sources/Intelligence/Tidier.swift`.

**The transcript is sent as a prompt.** `session.respond(to: trimmed)` puts the user's
words in the position a request goes. The model reads them as addressed to it and answers.
The instructions say "Do not answer", and Apple's refusal layer fires on the content before
any instruction wins. Telling a model not to respond to a prompt does not stop it being a
prompt.

**The guard only measures length.** `TidyGuard.accept` checks that the result is not empty,
not shorter than half the input, and not longer than double plus 40. A refusal appended to
a long paragraph is roughly a tenth longer than the input, so it sails through. The guard
cannot detect an answer, only a change of size.

## The plan

Ordered by payoff against risk. Each phase is shippable alone.

### Phase 0: stop the model answering

The live defect. Corrupting notes beats everything else on this list.

- Send the transcript as data, not as a request. Use guided generation: a `@Generable`
  struct with one `corrected` field, so the model's output is structurally a correction
  rather than a reply. A refusal has nowhere to go in that shape.
- Replace the length check with a divergence check. A tidy is a near-copy of its input by
  definition: it fixes punctuation and casing and drops fillers. Measure how much of the
  output is derived from the input and reject anything that introduces a run of new
  content. This catches refusals, answers, summaries and hallucinated sign-offs with one
  rule rather than a list of forbidden phrases.
- Log the four outcomes separately: unchanged, accepted, rejected, timed out. Without this
  the next phase is a guess.

Tests: feed the recorded refusal text through the guard and require rejection; feed real
tidy results through and require acceptance. Mutation per the repo standard.

### Phase 1: streaming transcription — withdrawn, measured and not worth it

**This phase was wrong and is kept here with its correction rather than deleted.**

It claimed streaming was the biggest win available on-device. That was an assumption. The
number it rested on, how long transcription actually takes, had never been measured,
because `take.transcribed` recorded words and confidence and no timing at all.

Measured since, on the model already installed, with real speech from `say` so the decoder
emits real tokens:

```
7.0s audio   ->  92ms      26 words
14.0s audio  -> 104ms      52 words
27.9s audio  -> 214ms      99 words      RTF 0.008
model load                 267ms, once
```

Transcription is about 200ms. The tidy pass is a median 1655ms. Streaming would save
perhaps 200ms of a roughly 1.9 second wait, and the post-release wait is almost entirely
the model pass, which streaming does not touch.

Two things that were also assumed here and are now checked. Streaming does not need the
Parakeet Unified model: `SlidingWindowAsrManager` does pseudo-streaming on the same v2 TDT
models already installed. And the latency is not hidden in model loading: that is 267ms
once, not per take.

So the work stands, the conclusion does not. **Latency is the tidy stage, and nothing
else.** Phase 3 is where that gets decided, and it is the real Phase 1.

<details>
<summary>What the phase originally said</summary>

The dependency already has it.

`FluidAudio` ships `StreamingUnifiedAsrManager` with `appendAudio`, `processBufferedAudio`,
`getPartialTranscript` and `finish`. Murmur uses none of it: `ParakeetTranscriber` hands the
whole buffer over after recording stops.

- Feed audio to the recogniser while the key is held, so on release most of the work is
  done and only the tail remains.
- Show the partial transcript in the pill while speaking, which is the thing that makes
  Wispr feel immediate.
- Measure before and after. The claim to beat is the current post-release wait; the target
  is that releasing the key produces text without a visible pause.

This also removes the argument for the tidy budget: text can be injected as soon as it is
ready and corrected in place afterwards, taking the model pass off the critical path
entirely.

</details>

### Phase 2: vocabulary boosting — withdrawn, it was measured and cut a month ago

**This phase was wrong too, and for a worse reason than Phase 1: the evidence against it
was already in this repository and this plan did not read it.**

`docs/superpowers/specs/2026-09-16-refinery-design.md` §1.2, "Vocabulary boosting is slower
and worse, so it is cut", measured it against a vocabulary of `Murmur` and
`4th Street Agency`:

| take | transcribe | rescore | result |
|---|---|---|---|
| 1.6s | 0.082s | 0.251s | `Let's ship murmur today` became `Let's Murmur` |
| 6.1s | 0.096s | 0.302s | dropped a word the raw transcript had right |

It cost roughly three times transcription, rewrote whole spans rather than correcting
terms, made both takes worse, and never applied the capitalisation it was given. The note
on `VocabularyRule` says the same thing in the source.

That spec set one condition for revisiting: "only if the library changes the rescoring
contract". It has not. FluidAudio has been pinned at 0.15.7, revision `41540ea`, since
before the measurement, and `Package.resolved` has not been touched since 15 September.

So the condition is not met and this stays cut. What the September spec found instead, in
§1.3, is that the accuracy problem is the microphone: takes with real errors were recorded
through AirPods, where opening the input drops the device to the hands-free profile at
24kHz. Clean-audio takes transcribed accurately. If dictation accuracy is worth work, that
is where the evidence points, and it is an input-routing problem rather than a text one.

<details>
<summary>What the phase originally said</summary>


The one place on-device genuinely lags is names, jargon and proper nouns, which is exactly
what `configureVocabularyBoosting(vocabulary:ctcModels:config:)` exists for. Murmur's
current `VocabularyRule` is string replacement after the fact, which can only fix a
mishearing it was told about in advance and in the exact wrong spelling.

Checked since writing this: it needs nothing new on the machine.
`SlidingWindowAsrManager.configureVocabularyBoosting(vocabulary:ctcModels:)` runs on the
same v2 TDT models already installed, and the CTC models it spots keywords with are already
cached as `parakeet-ctc-110m-coreml`. No download, no change of speech model.

- Feed the existing vocabulary list into the recogniser so the terms are favoured while
  decoding rather than patched afterwards.
- Consider seeding it from material already on the machine: note titles, folder names,
  calendar attendee names. Client names and product names are precisely what gets misheard.
- Keep `VocabularyRule` as a backstop; the two do not conflict.

Expected to move the three takes below 0.80 confidence, which is where the errors are.

</details>

### Phase 3: decide the tidy stage's future — the real first phase

The budget was cut from 2500ms to 800ms on 15 October, which is a guess at where the trade
sits and is marked as one in the source. The outcome logging now records `timedOut`
separately, so the next pass can set it on evidence.



With phases 0 and 1 done, the model pass is correct and off the critical path, and the
logging says what it actually contributes. Then choose with evidence:

- Keep it, now that it costs nothing visible.
- Or cut it, and put the effort into deterministic rules that run instantly.

Do not decide this before the logging from phase 0 exists. Right now the honest answer is
that nobody knows what it is worth.

### Phase 4: parity features

Only after the above. Listed so they are not forgotten, not costed.

- **Context-aware formatting.** The frontmost app is already sampled for `InjectionGuard`.
  The same reading could pick a register: a Slack message is not an email is not a commit
  message.
- **Edit commands.** `consumeWordTimings()` gives word-level timings, which is what "scratch
  that" and "make that a list" need in order to know what "that" refers to.

## What this plan does not do

- No cloud models, by decision. Accuracy on hard audio and unfamiliar proper nouns will
  stay somewhat behind a cloud recogniser, and phase 2 is the mitigation rather than a fix.
- No change to the vault guard or the privacy copy.
- `FluidAudio` stays pinned at 0.15.7 unless a phase needs otherwise; moving it is its own
  piece of work with its own verification.
