# Refinery: design

Plan 2. Cleans up a transcript between recognition and injection, and makes the input path
that degrades recognition visible and selectable rather than silent.

This supersedes §3.5 of the Murmur design spec. That section was written before there was a
working pipeline to measure. Measurements taken on 2026-09-16 contradicted three of its
assumptions, and this document records what replaced them.

## 1. What measurement changed

### 1.1 Parakeet already punctuates and capitalises

Real takes from the vault:

```
Quick test of murmur, see if it can pull in the appropriate uh text from this input.
```

Capitalised, comma, final stop. The Refinery does not need to add sentence punctuation or
casing, which removes the largest job §3.5 implied.

### 1.2 Vocabulary boosting is slower and worse, so it is cut

FluidAudio exposes decode-time context biasing through `VocabularyBoostingSession`. It was
measured against a vocabulary of `Murmur` and `4th Street Agency`:

| take | transcribe | rescore | result |
|---|---|---|---|
| 1.6s | 0.082s | 0.251s | `Let's ship murmur today` became `Let's Murmur` |
| 6.1s | 0.096s | 0.302s | dropped a word the raw transcript had right |

It costs roughly three times transcription, rewrites whole spans rather than correcting
terms, made both takes worse, and never applied the capitalisation it was given. Cut from
this plan. Revisit only if the library changes the rescoring contract.

The finding that matters more: raw Parakeet output on clean audio is close to perfect.

### 1.3 The accuracy problem is the microphone

The takes with real errors were recorded through AirPods. Opening a Bluetooth microphone
makes macOS switch the device from A2DP to the hands-free profile, which is mono at 24kHz
(measured: 48kHz idle, 24kHz while recording). Clean-audio tests transcribed accurately;
degraded-microphone takes produced `deposit` for `pause` and `Quick testimony` for a phrase
about a test.

Recognition quality is therefore an input-routing problem before it is a text problem, so
input device selection belongs in this plan rather than a later one.

### 1.4 ITN is real but aggressive

`FluidAudio.TextNormalizer` is public and linked by default (`isNativeAvailable` is true).
Measured behaviour:

| spoken | written |
|---|---|
| `two hundred and fifty dollars` | `$250` |
| `twenty five percent` | `25 percent` |
| `five five five one two three four` | `5551 234` |
| `four th street agency` | `4 th street agency` |
| `I'll be there in five minutes` | `in 5 minutes` |

The last three are regressions, one of them on the user's own company name. ITN ships wired
up but off by default.

## 2. Goals

1. Remove fillers without damaging the sentence around them.
2. Correct known terms deterministically, at negligible cost.
3. Expand spoken cues into stored text.
4. Make the input device selectable, and make it visible when it is degrading recognition.
5. Give all of the above an editing surface.

### Non-goals

- Pass 2, the model pass. Backtrack correction and tone shaping need `Intelligence`, which
  is a later plan. Nothing here may depend on a model being present.
- Per-app styles. In §3.5 a style selects a tone, which is a Pass 2 concept. Without Pass 2
  a style could only toggle rules on and off, which is speculation. Styles return with
  Intelligence.
- Decode-time vocabulary boosting, per §1.2.

## 3. Architecture

A new `Refinery` target, depending only on `MurmurCore`. No AppKit, no FluidAudio except
the optional ITN call, no file access. Configuration is passed in, never read from disk by
the refiner itself.

```swift
public struct Refinery: Sendable {
    public init(settings: RefinerySettings)
    public func refine(_ raw: String) -> String
}
```

Synchronous, non-throwing, and pure. A take cannot be lost or delayed by refinement.

### 3.1 Placement

`DictationController.commitCapture` gains one step:

```
recorder.stop() -> transcribe -> refine -> guard -> inject -> vault
```

Refinement happens before the injection guard evaluates context, so the text written to the
vault and the text sent to the cursor are the same string.

### 3.2 The no-regression guard

The failure mode observed in §1.2 was a rule returning confident, shorter, wrong text. The
refiner therefore checks its own output before returning it.

A single length threshold across the whole pipeline does not work, because two rules are
*supposed* to change length: filler removal shortens, snippet expansion lengthens. Removing
both fillers from `um uh yeah` correctly yields `Yeah`, which loses more than half the
characters and would trip a naive guard against a correct result. The guard is therefore
split by what each stage is allowed to do:

```
whole pipeline:       if refined is empty while raw was not        -> return raw
content-preserving
stages (vocabulary,   if output.count < input.count / 2            -> return that stage's
ITN, tidy):                                                            input unchanged
```

Filler removal and snippet expansion are exempt from the length check and bounded only by
the emptiness rule. Vocabulary, ITN and tidy may correct and reshape text but must never
delete half of it, which is exactly the property boosting violated.

A guard trip is a defect rather than a routine outcome, so it increments a counter the
tests can read, rather than being silently absorbed.

## 4. Rules

Applied in a fixed order. Each rule is a separate type with its own tests, and each is
individually disableable.

| # | Rule | Example |
|---|---|---|
| 1 | Filler removal | `Um, so I think` to `So I think` |
| 2 | Snippet expansion | `my work email` to the stored address |
| 3 | Vocabulary substitution | `murmur` to `Murmur` |
| 4 | ITN, off by default | `two hundred dollars` to `$200` |
| 5 | Tidy | collapse double spaces, remove space before punctuation |

### 4.1 Filler removal

Fillers are matched on whole words, case-insensitively, with their adjacent punctuation.
The hard part is the wreckage left behind, which is why tidy cannot be folded into this
rule:

| raw | refined |
|---|---|
| `Um, so I think` | `So I think` |
| `it can pull in the appropriate uh text` | `it can pull in the appropriate text` |
| `uh` alone | `uh` (guard: never empty a take) |

Removing a leading filler must drop the orphaned comma and re-capitalise the new first
word. A filler that is also a real word (`like`, `so`, `right`) is not in the default list;
the default list is `um, uh, er, ah, erm, mm`.

### 4.2 Vocabulary

An entry is a spoken form and a written form. Matching is case-insensitive on whole word
boundaries, longest phrase first so `4th Street Agency` wins over `street`.

```swift
public struct VocabularyEntry: Codable, Sendable, Equatable {
    public var spoken: String   // "four th street"
    public var written: String  // "4th Street"
}
```

Substitution cannot reorder or delete words. It replaces a matched span with its written
form and nothing else, which is precisely the property boosting lacked.

### 4.3 Snippets

A snippet is an exact spoken cue mapped to arbitrary text. Cues match only as complete
phrases, to avoid expanding a fragment inside a sentence. Snippets run before vocabulary so
an expansion can itself contain terms that vocabulary then corrects.

## 5. Input device selection

Murmur never silently overrides the system input. The user chose that device, and an app
that quietly records from somewhere else is harder to trust than one that records badly.
`InputDeviceSetting` therefore has two cases:

| case | behaviour |
|---|---|
| `systemDefault` (default) | whatever macOS selects, including Bluetooth |
| `specific(uid)` | a named device, falling back to the system default when absent |

`MicRecorder` sets the engine input device explicitly only in the `specific` case.
Device identity is by UID, since CoreAudio device IDs are not stable across reconnects.

### 5.1 Making the cost visible

Since Murmur will record through a Bluetooth microphone when asked to, the quality cost
from §1.3 has to be visible rather than silently absorbed. A take's input device and its
sample rate are detectable at capture time: a 24kHz mono Bluetooth input is the degraded
hands-free profile.

Surfaced in two places, both passive:

| surface | content |
|---|---|
| Menu | the current input device, flagged when it is in the degraded profile |
| Settings, General | the same, with the reason and the option to pick another device |

Deliberately **not** surfaced in the pill, and not per take. Plan 1 already established
that informational messages in the pill read as nagging, and a warning the user cannot act
on mid-sentence is worse than no warning.

### 5.2 Interaction with media pause

Plan 1 added a 1.5s delay before resuming media, to let a Bluetooth headset return to
A2DP. That delay is only needed when the take actually opened a Bluetooth input, so it
becomes conditional on the device used. A take recorded from a built-in or wired microphone
resumes music immediately, because no profile switch happened.

## 6. Settings

A SwiftUI `Settings` scene, opened from the existing menu. Tabs:

| tab | contents |
|---|---|
| General | pause media, input device, hotkey (display only) |
| Vocabulary | editable list of spoken and written pairs |
| Snippets | editable list of cue and expansion pairs |
| Fillers | editable word list, plus an enable toggle |
| Advanced | ITN toggle, vault location |

This is the largest single piece of work in the plan.

### 6.1 Storage

One `Codable` document at
`~/Library/Application Support/Murmur/settings.json`, written atomically through a
temporary file and a rename, so a crash mid-write cannot leave an unreadable file.

A corrupt or unreadable file falls back to defaults rather than refusing to launch, and the
bad file is preserved alongside as `settings.json.invalid` so nothing the user typed is
destroyed silently.

`pausesMediaDuringDictation` currently lives in `UserDefaults`. It is migrated into this
document on first launch and the old key is removed, so the preference already set does not
silently revert.

## 7. Vault

`DictationTake` gains `rawText: String?`, written only when refinement changed the text, so
the vault records both what was heard and what was typed.

The security redaction from Plan 1 applies to both fields. A take refused in a password
context currently stores a redaction placeholder in `text`; a `rawText` carrying the spoken
words would reopen exactly the hole that guard closed. This gets a dedicated test, and the
redaction is applied at the point the take is constructed rather than at each field.

## 8. Testing

| area | approach |
|---|---|
| Each rule | golden-file tables of raw and expected, including the wreckage cases in §4.1 |
| Whole refiner | idempotence: `refine(refine(x)) == refine(x)` |
| No-regression guard | inputs that trip it, and the §3.2 cases that must not, such as `um uh yeah` |
| Redaction | a refused take writes no spoken words in either field |
| Latency | `refine()` under 5ms on a long input, so the speed promise is enforced by the suite |
| Settings | round-trip encode and decode, atomic write, corrupt file falls back to defaults |
| Migration | an existing UserDefaults value survives into the new store |
| Input device | selection resolves correctly when the preferred device is absent, and `systemDefault` never overrides the system choice |
| Degraded input detection | a 24kHz mono Bluetooth input is flagged, a 48kHz built-in input is not |

Every new test is mutation-tested, per the practice established in Plan 1.

## 9. Risks

| risk | handling |
|---|---|
| A rule damages good text | no-regression guard, plus golden files per rule |
| Filler list too aggressive | conservative default list, user-editable, ambiguous words excluded |
| User keeps dictating on Bluetooth and blames Murmur for the errors | the degraded profile is named in the menu and in Settings, so the cause is visible and one click from a fix |
| Settings window grows past its budget | tabs are independent; Vocabulary and General are the minimum useful set |
| ITN tempting to enable by default later | the regressions in §1.4 are recorded here as the reason it is off |

## 10. Decisions taken

**Murmur records from the system input device, including Bluetooth.** The alternative was
an `automatic` mode that silently switched to the built-in microphone whenever the system
default was Bluetooth. Rejected: an app that quietly records from a different device than
the one the user selected is harder to trust than one that records badly, and the quality
cost is recoverable by choosing a device while a surprise is not. The cost from §1.3 is
made visible instead, per §5.1.

This means recognition on a Bluetooth microphone stays as measured in §1.3, and the
Refinery's deterministic rules cannot repair it. That is an accepted consequence, not an
oversight: the vocabulary rules fix known terms, and mis-hearings caused by a 24kHz mono
input are fixed by changing input, which is now one click away in Settings.
