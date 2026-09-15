# Spike 001: FluidAudio Parakeet round trip

Date: 2026-09-15. FluidAudio version: 0.15.7 (revision `41540ea237350afe5117a082b5c28eda642d0612`, from `Package.resolved`). Machine: Apple M4, 32 GB, macOS 27.0 (Build 26A428).

## Result
Worked, with one required code change: the brief's `main.swift` as written does not compile under Swift 6 language mode. See "API surprises" below.

## Measured

- **Cold model download and load: 36.40s**, 451 MB on disk at `/Users/isaacwinters/Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v2`. Breakdown from the log timestamps: HuggingFace download of 22 files took ~23s (16:15:05 → 16:15:28), then Core ML compilation of the four `.mlmodelc` bundles took ~13s, almost all of it the Encoder (`Compiled model Encoder.mlmodelc in 12764.60 ms`). Preprocessor/Decoder/JointDecision compiled in under 80ms each. Raw evidence in "Raw console evidence" below.
- **Warm model load: 0.135s.** This is not slow. All four models were already-compiled `.mlmodelc` bundles on disk, so warm load is just reading and instantiating them, not recompiling. The 13-second Encoder compile only happens once, the first time that model is ever loaded on the machine.
- **Transcribe, short (3.66s) fixture: 0.106s wall (cold run), 0.102s wall (warm run), real-time factor ~34.5x (cold) / ~35.9x (warm).** See "Real-time factor: short clip vs. long clip" below — this number is a short-clip artifact dominated by fixed per-call overhead, not a representative throughput figure. Task 6 should not plan against it.
- **Confidence: 0.996** (0.99607694) on both runs, identical.
- **Token timings returned: yes, 29 tokens** on both runs.

## Transcript
Reference: The launch is pinned to the fourteenth and the pricing page ships Thursday.
Actual:    The launch is pinned to the 14th and the pricing page ships Thursday

The only divergence is number normalization: Parakeet renders "fourteenth" as the numeral "14th". Every other word is exact, including "pinned," "pricing," and "Thursday," which are the words most likely to get mangled by a smaller/faster model. Confidence 0.996 on a single pass is a strong signal for a `say`-synthesized fixture; a real human recording (noisier, more natural prosody) would be a better test of production accuracy, but was not captured for this spike.

## Fixture size
The brief's Step 1 command records "roughly 10 seconds," but `say` speaking the given reference sentence at its default rate produces only 3.66s of audio (58,522 samples at 16kHz). This is because the sentence is short, not a bug in the recording steps. The initial RTF numbers above (~35x) were measured on this ~3.7s fixture. That turned out to matter: see below.

## Real-time factor: short clip vs. long clip

The initial finding reported RTF "holds at ~35x regardless" between cold and warm runs. That statement is true but addresses the wrong variable — cache state, not clip length — and FluidAudio's own documentation claims ~120x on an M4 Pro. 35x left standing as the representative number would make Task 6 size latency expectations about 3x too pessimistically. This was checked with data rather than left as prose.

A second fixture was generated with `say` from several paragraphs of ordinary prose, converted the same way as the primary fixture (`afconvert -f WAVE -d LEI16@16000 -c 1`), landing at 60.50s of audio (967,931 samples) — longer than the requested "roughly 45 seconds," but a valid long-clip data point. It was not committed to the repo; it lived at `/tmp/long.wav` for the duration of this measurement only. Both fixtures were then run back-to-back in the same warm session (models already resident on disk from earlier runs in this spike, no download or recompilation in either run):

| Fixture | Audio duration | Transcribe wall time | Real-time factor |
|---|---|---|---|
| Short (`Tests/Fixtures/hello.wav`) | 3.658s | 0.1019s | **35.9x** |
| Long (`/tmp/long.wav`, prose) | 60.496s | 0.3584s | **168.8x** |

RTF climbs substantially with clip length. **The 35x figure from the short fixture is a short-clip floor, not a representative throughput number** — it is dominated by fixed per-call overhead that a 3.66s clip is too short to amortize. The 168.8x figure on a ~60s clip is closer to (and in fact exceeds) FluidAudio's published ~120x on M4 Pro, which is consistent given this is an M4 (non-Pro) but with only one concurrent transcription and a clean warm state.

Fitting a line through the two points (`wall = a + b × duration`) isolates the fixed overhead from the marginal per-second cost:

- `b` (marginal wall-seconds per audio-second) = (0.3584020 − 0.1018730) / (60.496 − 3.658) = **0.0045133**, i.e. a marginal/asymptotic real-time factor of **~221.6x** once fixed overhead is amortized away.
- `a` (fixed per-call overhead) = **~85.4ms**, computed consistently from both data points (0.08536s from the short fixture, 0.08536s from the long fixture). Note what this consistency does and does not show: a line through exactly two points has zero degrees of freedom, so solving for `b` from both points and then recovering an identical `a` from either one individually is guaranteed by algebra, not evidence that the pipeline is actually linear. Any curve through those same two points — not just a line — would reproduce this same agreement. A two-point fit can report a slope and an intercept; it cannot validate itself as the right model. That requires a third, independent measurement, below.

### Checking the model: a third point at ~15s

Before measuring, the two-point model's prediction for a ~15s clip was computed and written down here first, so the check is auditable against a real prediction rather than a number picked after the fact:

`predicted_wall = 0.08536496892242411 + 0.004513330720578428 × duration`

A third fixture was then generated (`say` → `afconvert -f WAVE -d LEI16@16000 -c 1`, not committed, deleted after use), landing at **18.3955s** of audio (294,328 samples) — inside the gap between the 3.66s and 60.5s points, though longer than the "roughly 15 seconds" target since the prose ran long at `say`'s default rate. For this duration the model predicts:

`predicted_wall = 0.08536496892242411 + 0.004513330720578428 × 18.3955 = 0.16839s (168.4ms)`

It was then run in the same warm session as a re-run of the short fixture (no download or recompile in either run, models already resident):

| Fixture | Audio duration | Predicted wall | Measured wall | Error |
|---|---|---|---|---|
| Mid (`/tmp/mid.wav`, prose) | 18.3955s | 0.16839s (168.4ms) | **0.19023s (190.2ms)** | **+21.8ms (+13.0%)** |
| Short re-run (`Tests/Fixtures/hello.wav`) | 3.658s | — | 0.09736s | consistent with the three earlier short-fixture wall times: 0.1060s (cold run), 0.1018s and 0.1019s (both warm) |

**The prediction missed by 13%.** The model under-predicted: actual wall time at 18.4s of audio was 190.2ms against a predicted 168.4ms, a 21.8ms gap that is roughly a quarter of the fixed-overhead term itself. This is a genuine three-point check, not a self-confirming two-point fit — the third point was not used to derive `a` or `b`, and in this case the model did not land close. The token counts do not explain it: tokens per second of audio is 7.93 (short, 29 tokens / 3.658s), 6.63 (mid, 122 / 18.4s), and 6.56 (long, 397 / 60.5s) — roughly constant within about 20%, not disproportionate, so a per-token or per-chunk cost that scales with transcript length is not supported by this evidence and is dropped as a hypothesis. The miss remains unexplained: it may be ordinary run-to-run variance (each duration was only measured once), or 18.4s of continuous prose may exercise FluidAudio's internal sliding-window/chunking path differently than either the very short single-chunk clip or the specific 60s clip measured, but neither has been checked. This spike did not investigate further.

**On this evidence, the two-point line is not a validated formula — it is a rough envelope, and Task 6 should treat it as one.** The correct summary of what three points supports: transcription wall time is small relative to audio duration across the whole 3.66–60.5s range measured (worst case observed: 190ms of processing for 18.4s of audio, still a real-time factor over 90x even at the miss), fixed per-call overhead is on the order of tens to a low hundred of milliseconds rather than seconds, and RTF genuinely improves with clip length rather than holding flat at the ~35x seen on the shortest clip. But the specific numbers `85ms` and `221.6x` should not be read as precise constants — they are two-point estimates that a third point missed by 13%, and nothing has been tested below 3.66s, above 60.5s, in a cold state, or across repeated/concurrent takes.

**What Task 6 should plan against:** budget per-take transcription latency generously — say, under 250ms for takes up to a minute long, based on the worst measured point (190ms at 18.4s) plus margin — rather than computing an exact figure from the fixed-overhead/marginal-RTF formula above. The formula is a useful mental model (there is a real fixed cost, and RTF genuinely rises with length) but is not precise enough to hard-code. The one number that has held across all four runs and both fixtures is that transcription is fast enough to be imperceptible next to the length of a dictation take; the 35x number from the shortest clip alone should not be used on its own for capacity or latency planning.

## Raw console evidence

Cold model download and load (from `/tmp/spike-cold-run.log`), showing the ~23s HuggingFace download and the one-time ~13s Encoder compile:

```
[16:15:05.077] [INFO] [FluidAudio.AsrModels] Downloading ASR models to: /Users/isaacwinters/Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v2
[16:15:05.082] [INFO] [FluidAudio.DownloadUtils] Host environment: macOS Version 27.0 (Build 26A428), arch=arm64, chip=Apple M4, cores=10/10, mem=32 GB, rosetta=false
[16:15:05.082] [INFO] [FluidAudio.DownloadUtils] Models not found in cache at /Users/isaacwinters/Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v2
[16:15:05.082] [INFO] [FluidAudio.DownloadUtils] Downloading parakeet-tdt-0.6b-v2 from HuggingFace...
[16:15:06.533] [INFO] [FluidAudio.DownloadUtils] Found 22 files to download
[16:15:24.226] [INFO] [FluidAudio.DownloadUtils] Downloaded 10/22 files
[16:15:28.081] [INFO] [FluidAudio.DownloadUtils] Downloaded 20/22 files
[16:15:28.428] [INFO] [FluidAudio.DownloadUtils] Downloaded 22/22 files
[16:15:28.429] [INFO] [FluidAudio.DownloadUtils] Downloaded all required models for parakeet-tdt-0.6b-v2
[16:15:28.505] [INFO] [FluidAudio.DownloadUtils] Compiled model Preprocessor.mlmodelc in 76.32 ms
[16:15:41.270] [INFO] [FluidAudio.DownloadUtils] Compiled model Encoder.mlmodelc in 12764.60 ms
[16:15:41.329] [INFO] [FluidAudio.DownloadUtils] Compiled model Decoder.mlmodelc in 57.66 ms
[16:15:41.361] [INFO] [FluidAudio.DownloadUtils] Compiled model JointDecision.mlmodelc in 31.91 ms
[16:15:41.361] [INFO] [FluidAudio.AsrModels] Successfully downloaded ASR models
model load: 36.39856791496277s
samples: 58522 (3.657625s of audio)
text: The launch is pinned to the 14th and the pricing page ships Thursday
confidence: 0.99607694
transcribe wall time: 0.10602295398712158s
reported processingTime: 0.10575103759765625s
real-time factor: 34.498425694159444x
token timings: 29
```

Warm model load, short fixture, from the original warm run (`/tmp/spike-warm-run.log`):

```
[16:15:50.777] [INFO] [FluidAudio.AsrModels] ASR models already present at: /Users/isaacwinters/Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v2
[16:15:50.909] [INFO] [FluidAudio.ASR] AsrManager loaded successfully with provided models
model load: 0.1345900297164917s
samples: 58522 (3.657625s of audio)
text: The launch is pinned to the 14th and the pricing page ships Thursday
confidence: 0.99607694
transcribe wall time: 0.10175693035125732s
reported processingTime: 0.10151803493499756s
real-time factor: 35.944726195789826x
token timings: 29
```

Long fixture and short-fixture re-run, back to back in the same warm session (`/tmp/spike-long-run.log`, `/tmp/spike-short-rerun.log`):

```
=== LONG FIXTURE (60.5s) ===
model load: 0.13562703132629395s
samples: 967931 (60.4956875s of audio)
confidence: 0.9936683
transcribe wall time: 0.3584020137786865s
reported processingTime: 0.3574270009994507s
real-time factor: 168.79282251286716x
token timings: 397

=== SHORT FIXTURE (3.66s), same warm session ===
model load: 0.1083989143371582s
samples: 58522 (3.657625s of audio)
text: The launch is pinned to the 14th and the pricing page ships Thursday
confidence: 0.99607694
transcribe wall time: 0.10187304019927979s
reported processingTime: 0.10166096687316895s
real-time factor: 35.903758176305594x
token timings: 29
```

Mid fixture (prediction check) and short-fixture re-run, back to back in the same warm session (`/tmp/spike-mid-run.log`, `/tmp/spike-short-rerun2.log`):

```
=== MID FIXTURE (~18.4s) ===
model load: 0.1374739408493042s
samples: 294328 (18.3955s of audio)
confidence: 0.98858345
transcribe wall time: 0.19022703170776367s
reported processingTime: 0.18976998329162598s
real-time factor: 96.7028704325266x
token timings: 122

=== SHORT FIXTURE re-run, same warm session ===
model load: 0.1135549545288086s
samples: 58522 (3.657625s of audio)
text: The launch is pinned to the 14th and the pricing page ships Thursday
confidence: 0.99607694
transcribe wall time: 0.09735500812530518s
reported processingTime: 0.09712600708007812s
real-time factor: 37.5699727259258x
token timings: 29
```

## API surprises

- **The brief's `main.swift`, written as flat top-level code, fails to compile.** The exact error:

  ```
  Spikes/asr/main.swift:19:67: error: actor-isolated var 'state' cannot be passed 'inout' to 'async' function call
  ```

  Cause: `AsrManager` is declared as `public actor AsrManager` (in `AsrManager.swift`), so `transcribe(_:decoderState:)` is actor-isolated to the manager's own actor, not to `MainActor`. Top-level `var` declarations in a `main.swift` entry point are implicitly `MainActor`-isolated. Swift 6's strict concurrency checking will not let a `MainActor`-isolated `inout` parameter cross into a call on a different actor, because it can't guarantee exclusive access across the `await` suspension point.

  Fix used: wrap the entire body in a plain `async throws` top-level function (`func runSpike() async throws { ... }`) and call `try await runSpike()` as the only top-level statement. A function declared in the file is not itself forced onto `MainActor` the way top-level executable statements are, so `state` inside it is a plain local var with no actor affinity, and the `inout` pass to the actor-isolated `transcribe` compiles cleanly. No other code changes were needed — the call sequence, types, and property names in the brief (`AsrModels.downloadAndLoad(version:)`, `AsrManager(config:)`, `manager.loadModels(_:)`, `AudioConverter().resampleAudioFile(_:)`, `TdtDecoderState()`, `manager.transcribe(_:decoderState:)`, and the `ASRResult` fields `text`/`confidence`/`duration`/`processingTime`/`tokenTimings`) are all correct as given.

- Everything else in the brief's code matched the resolved 0.15.7 source exactly: no `source:` parameter on `downloadAndLoad`, `TdtDecoderState()` public init takes no required arguments, `AsrManager(config: .default)` compiles, and `ASRResult` exposes all five fields used.

## Decisions this forces

- **Manager lifetime: long-lived, held across takes — but for latency headroom rather than because warm load is slow.** Warm load measured at 0.135s, which is fast enough that constructing a fresh `AsrManager` per take would probably be tolerable on its own. However: (a) the first-ever load on a given machine pays a one-time ~13s Core ML Encoder compile that cannot be predicted or hidden inside a single dictation take, so the app should trigger `downloadAndLoad`/`loadModels` once at app launch or on first use, never lazily inside the hotkey-to-transcript path; and (b) re-loading models on every take adds ~135ms of dead time per take for no benefit once the manager is already warm in memory. Task 6 should construct one `AsrManager` (plus one `AsrModels` load) at app startup or on first dictation, and hold both alive for the life of the process, reusing them across takes. A fresh `TdtDecoderState()` per take is still correct and cheap (it's a lightweight decoder state, not a model reload).
- **Model version: v2 confirmed**, no change needed. `.v2` resolved and downloaded successfully as `parakeet-tdt-0.6b-v2`, is English-only as documented, and produced accurate output.
- **Anything in the plan's stated API that turned out wrong:** only the compile issue above (top-level `inout` across actor isolation). No API name, parameter, or type in the brief was wrong; the fix is purely a Swift 6 concurrency structuring change to the spike's `main.swift`, not a change to any FluidAudio call.

## Incidental observation
This machine already had a *different* Parakeet variant (`parakeet-tdt-0.6b-v3` and a `parakeet-tdt-0.6b-v3-coreml` folder) cached under `~/Library/Application Support/FluidAudio/Models/` from an unrelated third-party app (TypeWhisper), confirming the model cache directory is shared per-user, keyed by version/variant name, and not namespaced per consuming app. This spike's `.v2` download did not collide with or reuse that existing cache, and the 36.4s cold-load number above is a genuine cold download for v2, not warmed by the pre-existing v3 files.
