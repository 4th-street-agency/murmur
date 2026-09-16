# Spike 002: hotkey interception

**Status: run complete (Phase B, Isaac, real hardware). Findings below.**

The probe (`Spikes/hotkey/main.swift`, target `spike-hotkey`) was built in Phase A and
run by hand in Phase B — real hardware key presses were required because synthesized
events would prove nothing about what actually reaches a `CGEventTap` on this machine.
This document (Phase C) records what was observed, what was inferred from it, and what
remains unknown. Those three categories are kept separate throughout; nothing below is
invented or rounded beyond what was actually seen.

**Hardware:** MacBook Air (M4). This keyboard has no F13 key, so F13 could not be
tested on this machine and is not a viable default here regardless of what the tap
would do with it.

## Caution for anyone re-running this probe

The probe is effectively a keylogger: it prints every keystroke it sees to the
terminal. During Isaac's run it captured text he was typing for unrelated purposes,
because the tap has no way to distinguish "test input" from normal use. Anyone
re-running it should know this going in, and it should not be left running longer than
the test requires. This is a caution, not a defect in the probe.

## How to run it

Two modes, selected by a flag — no need to hand-edit the source between runs.

**Observe only** (`.listenOnly`; nothing is consumed, every key behaves normally):

```bash
swift run spike-hotkey
```

**Swallow candidates** (`.defaultTap`; returns `nil` for fn, right Cmd, right Option,
F13, and F5, to test whether they can be consumed before macOS acts on them):

```bash
swift run spike-hotkey --swallow
```

Either command prints its mode, the five keys to try in order, and how to exit
(Ctrl-C) on launch. The first run will print an Accessibility instruction and exit if
the terminal isn't yet trusted; grant it in System Settings > Privacy & Security >
Accessibility and re-run.

## What was established (directly measured)

**`fn` produced zero events.** Not one line, across an entire session of heavy typing.
The probe was demonstrably alive and working the whole time, because every other key
logged correctly throughout. Conclusion: `fn` does not reach a `CGEventTap` on this
hardware at all, and cannot be used as the hold-to-talk key.

**Every other key that was typed produced clean, distinct DOWN and UP events**, with
correct keycodes and correctly labelled modifier flags. Verbatim sample from the
terminal buffer:

```
left Shift DOWN  keycode=56 flags=131330
left Shift UP    keycode=56 flags=256
Space DOWN  keycode=49 flags=256
Space UP    keycode=49 flags=256
```

From this sample: the baseline flag value with no modifiers held is `256`. `131072`
(`0x20000`, `maskShift`) plus `256` is `131328` — but the observed value while Shift was
held is `131330`, two higher. That extra `0x2` is not noise: it's
**`NX_DEVICELSHIFTKEYMASK`**, Apple's device-dependent bit that identifies *left* Shift
specifically, as opposed to right Shift. The correct decomposition of the observed
`131330` is:

```
0x20000 (131072)  maskShift                 modifier class (either Shift key)
0x00100 (256)     baseline, always set
0x00002 (2)       NX_DEVICELSHIFTKEYMASK    identifies LEFT specifically
```

Flags return to `256` on release. Press and release are reliably distinguishable for
every key that registers — this is the exact property hold-to-talk depends on, and it
holds for ordinary keys and for left Shift as tested.

**Discovery, not just an arithmetic fix:** macOS's device-dependent modifier bits mean
**left and right modifiers are distinguishable from the flags value alone**, not only
by keycode. This directly contradicts the plan document's assertion that left/right
modifiers are told apart "by keycode, not by flags" — that claim is wrong, or at best
incomplete, and this observed data disproves it. The full table of device-dependent
bits (from `NSEvent`/`IOLLEvent.h`, not independently re-verified against this
hardware beyond the left-Shift case above):

```
left  Control  0x00000001      right Control  0x00002000
left  Shift    0x00000002      right Shift    0x00000004
left  Command  0x00000008      right Command  0x00000010
left  Option   0x00000020      right Option   0x00000040
```

Only the left-Shift row (`0x2`) is actually confirmed by observed data in this spike;
the rest of the table is a documented Apple constant, carried here for Task 9's
reference, not a measurement.

**The swallow test was moot and was not meaningfully run.** It exists to test whether a
candidate key can be consumed (return `nil` from the tap callback) before macOS acts on
it. Since `fn` never registers at the tap at all, there was nothing to swallow — you
cannot suppress an event that never arrives. Recorded as untested, not as "swallow
failed."

## What was inferred (not directly measured, but grounded in a measurement above)

**Left Control (keycode 59, `maskControl` / `0x40000` / `262144`) is the chosen
binding**, but it was not separately run through the probe. The inference rests on
Shift's measured behavior above: left-hand modifier keys on this hardware register at
the tap with a distinct DOWN/UP pair and a distinguishing keycode, the same mechanism
Control would use. This is inference from a sibling key, not a direct measurement of
Control itself.

**A testable prediction, derived from the observed Shift data, not a measurement:**
applying the same decomposition to left Control (`maskControl` `0x40000` + baseline
`0x100` + `NX_DEVICELSHIFTKEYMASK`'s Control counterpart, left Control's
device-dependent bit `0x00000001`) predicts flags of `0x40000 + 0x100 + 0x1` =
**`0x40101` (262401)** at keycode 59 when left Control is held alone. This number has
not been observed anywhere in this spike. Task 9 should verify it as its first act
before relying on it.

Isaac already uses left Control for dictation with another tool and is replacing that
tool's binding with Murmur's (per Isaac, in conversation — not something the probe
observed), which is the practical reason it's the choice here independent of the
probe result.

**Swallowing is probably unnecessary for a modifier-key binding** — reasoning, not yet
tested. A modifier held alone produces no character and most applications do nothing
observable with it in isolation, unlike `fn`, which triggers a system-level action
(emoji picker / dictation) that a hold-to-talk feature would need to suppress. Chords
built on Control (see below) must pass through to the underlying app regardless, so a
Control-based binding likely doesn't need swallow behavior the way `fn` would have. This
has not been tested and should not be treated as established.

## What remains unknown

**Right Command (keycode 54), right Option (keycode 61), and F5 (keycode 96) were not
individually confirmed.** They appear in the probe's swallow-candidate list and in the
original plan, but nothing in the observed data confirms their keycodes, their
DOWN/UP behavior, or their swallowability on this hardware. Record them as unverified;
do not assert the plan's values as fact.

**F13** has no physical key on this MacBook Air (M4) and so could not be tested at all,
on this machine or in general for any Mac that lacks it.

## Per-key results

| Key | Event arrives at tap | Press/release distinct | Keycode | Swallowable | Basis |
|---|---|---|---|---|---|
| fn | No — zero events across a full session | N/A (never arrives) | N/A | Untested (nothing to swallow) | Directly measured |
| left Shift | Yes | Yes | 56 | Not tested (not a swallow candidate) | Directly measured |
| left Control | Not tested | Not tested | 59 (documented keycode, not observed here) | Not tested | Inferred from left Shift's measured behavior |
| right Cmd | Not tested | Not tested | 54 (plan value, unconfirmed) | Not tested | Unverified |
| right Option | Not tested | Not tested | 61 (plan value, unconfirmed) | Not tested | Unverified |
| F5 | Not tested | Not tested | 96 (plan value, unconfirmed) | Not tested | Unverified |
| F13 | Not tested — key does not exist on this hardware | N/A | N/A | N/A | Hardware limitation, not a probe result |

## Decision

Default key: **left Control** (keycode 59, `maskControl` / `0x40000`).

Reason: `fn` is eliminated outright — it never reaches the tap on this hardware, full
stop. F13 doesn't exist on Isaac's machine. Right Cmd, right Option, and F5 were never
tested, so none of them can be recommended over an alternative that already has
Shift's measured DOWN/UP/keycode behavior as a proxy. Left Control is also what Isaac
already reaches for on this machine for dictation with another tool, which he is
replacing.

Fallbacks offered in Settings: not decided in this spike — out of scope for a
throwaway hardware probe. Whatever the eventual Settings UI offers, it should not
default to `fn`, since `fn` is now known not to work on at least this hardware.

Does fn require the user to set it to "Do Nothing"? Moot — `fn` cannot be used as the
hold-to-talk key at all on this hardware, so there's no "Do Nothing" workaround to
apply. This question, as posed, assumed `fn` would be swallowable; that assumption is
now disproven for this machine.

## Findings that constrain later work

### A. The chord problem (hard requirement on Task 9)

Left Control is used constantly in chords: Ctrl-C, Ctrl-A, Ctrl-E, Ctrl-D, and many
more depending on the app. A naive implementation that begins capturing audio the
instant Control goes down would start a dictation take on every single one of those
chords, which is unacceptable.

Any modifier-key binding therefore requires two things that `HotkeyStateMachine`
(Task 9) currently has neither of:

1. **A hold threshold before capture begins** — roughly 250ms. This is a reasoned
   starting value, not a measurement: no timing was captured anywhere in this spike,
   and it should be tuned against real use once Task 9 exists. Control must be held
   alone for this long before Murmur treats it as the start of a dictation take.
2. **Abandonment of the take if any other key goes down before the threshold elapses**,
   letting the chord pass through to the OS/app untouched, as if Murmur weren't
   watching at all.

This is not optional polish — without it, Control cannot be used as the hold-to-talk
key without breaking every Control-chord shortcut in every app.

### B. Swallowing is probably unnecessary for a modifier binding — but untested

See "What was inferred" above. A modifier held alone does nothing on its own in most
apps, unlike `fn`, which triggers a system action that would need active suppression.
Combined with the fact that chords must pass through regardless (finding A), a
Control-based binding likely doesn't need swallow logic the way an `fn`-based one
would have. This is reasoning carried over from the Shift/fn observations, explicitly
not yet tested against real Control-chord behavior under load, and should be verified
before being relied on in Task 9.

## Gotchas found

The probe's tap-recovery logic (`.tapDisabledByTimeout` / `.tapDisabledByUserInput`
re-enabling the tap, with a printed line when it does) and its up-front Accessibility
trust check were not reported as firing during the real run — no note of either came
up in what Isaac observed or in the terminal buffer reviewed. The main finding of the
run was behavioral (fn is silent at the tap), not a probe-robustness issue.

The one operational gotcha worth flagging for future readers is the keylogger caution
above: the probe has no filtering, so a real run captures real typing, not just the
keys under test.

## Measured on hardware, 16 September 2026

Step 9 of Task 9 was run by Isaac holding keys against a live `CGEventTap`. This converts
three rows below from prediction to measurement.

| Key | Keycode | Observed flags | Decomposition | Was |
|---|---|---|---|---|
| left Control | 59 | `262401` (`0x40101`) | `0x40000` + `0x100` + `0x1` | predicted, now **measured** |
| left Shift | 56 | `131330` (`0x20102`) | `0x20000` + `0x100` + `0x2` | already measured, reconfirmed |
| left Command | 55 | `1048840` (`0x100108`) | `0x100000` + `0x100` + `0x8` | documented constant, now **measured** |

The left-Control prediction stated earlier in this document was exact. `HotkeyKey.leftControl`
needed no correction.

Two consequences worth keeping:

- The device-bit model is now confirmed on real hardware for three different modifiers, not
  extrapolated from one. It predicted both new observations correctly before either was taken.
- `HotkeyKey.matches(flags:)` requires the class bit **and** the side bit. A wrong device bit
  would let right Control fire a left Control binding. That mechanism is now verified rather
  than assumed.

Still unmeasured: right Control (`0x2000`), right Shift (`0x4`), right Command (`0x10`), and both
Option bits (`0x20` / `0x40`). They come from Apple's documented constants and the model has now
predicted correctly three times out of three, but they remain untested on this machine.
