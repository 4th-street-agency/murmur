# Spike 001: FluidAudio Parakeet round trip

Date: 2026-09-15. FluidAudio version: 0.15.7 (revision `41540ea237350afe5117a082b5c28eda642d0612`, from `Package.resolved`). Machine: Apple M4, 32 GB, macOS 27.0 (Build 26A428).

## Result
Worked, with one required code change: the brief's `main.swift` as written does not compile under Swift 6 language mode. See "API surprises" below.

## Measured

- **Cold model download and load: 36.40s**, 451 MB on disk at `/Users/isaacwinters/Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v2`. Breakdown from the log timestamps: HuggingFace download of 22 files took ~23s (16:15:05 → 16:15:28), then Core ML compilation of the four `.mlmodelc` bundles took ~13s, almost all of it the Encoder (`Compiled model Encoder.mlmodelc in 12764.60 ms`). Preprocessor/Decoder/JointDecision compiled in under 80ms each.
- **Warm model load: 0.135s.** This is not slow. All four models were already-compiled `.mlmodelc` bundles on disk, so warm load is just reading and instantiating them, not recompiling. The 13-second Encoder compile only happens once, the first time that model is ever loaded on the machine.
- **Transcribe 10s fixture: 0.106s wall (cold run), 0.102s wall (warm run), real-time factor ~34.5x (cold) / ~35.9x (warm).** Note the actual fixture is 3.66s of audio, not 10s (see "Fixture size" below).
- **Confidence: 0.996** (0.99607694) on both runs, identical.
- **Token timings returned: yes, 29 tokens** on both runs.

## Transcript
Reference: The launch is pinned to the fourteenth and the pricing page ships Thursday.
Actual:    The launch is pinned to the 14th and the pricing page ships Thursday

The only divergence is number normalization: Parakeet renders "fourteenth" as the numeral "14th". Every other word is exact, including "pinned," "pricing," and "Thursday," which are the words most likely to get mangled by a smaller/faster model. Confidence 0.996 on a single pass is a strong signal for a `say`-synthesized fixture; a real human recording (noisier, more natural prosody) would be a better test of production accuracy, but was not captured for this spike.

## Fixture size
The brief's Step 1 command records "roughly 10 seconds," but `say` speaking the given reference sentence at its default rate produces only 3.66s of audio (58,522 samples at 16kHz). This is because the sentence is short, not a bug in the recording steps. The RTF and latency numbers above are for this ~3.7s fixture. Since transcribe wall time was ~0.1s either way and real-time factor holds at ~35x regardless, this is unlikely to change the qualitative finding, but a longer fixture would give a firmer number for longer dictation takes.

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
