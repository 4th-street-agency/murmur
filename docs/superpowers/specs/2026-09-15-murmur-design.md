# Murmur: design

A fully local macOS dictation and meeting-notes app. Modelled on Aside (heyaside.com) for
storage, agent access and note structure, and on Wispr Flow (wisprflow.ai) for the dictation
refinement layer, but running entirely on-device with no vendor account and no hosted relay.

**Status:** design approved 15 September 2026. Awaiting spec review before planning.
**Author:** Isaac Winters. **Target user:** Isaac only, on one Mac.

---

## 1. Goals

1. Hold a key anywhere on the Mac, speak, and clean text lands at the cursor in any app.
2. Record any meeting from system audio plus microphone, with no bot joining the call.
3. Every artefact is a Markdown file in a folder Isaac owns. Obsidian opens it, Git tracks it.
4. Nothing leaves the Mac. Transcription, diarization and summarization all run on-device.
5. Agents reach the data over MCP, with live meeting access off by default.

### Non-goals

Windows, iOS, team features, sharing, licensing, payments, code signing, notarization,
auto-update, telemetry, and any hosted component. This is a personal tool. Signing and
distribution can be added later without touching the architecture.

---

## 2. Verified platform facts

Measured on the target machine, 15 September 2026.

| Check | Result |
|---|---|
| macOS | 27.0 (build 26A428) |
| Chip / RAM | Apple M4, 32 GB |
| Toolchain | Xcode 27.0, Swift 6.4 |
| `Speech.framework`: `SpeechAnalyzer`, `SpeechTranscriber`, `DictationTranscriber`, `SpeechDetector`, `AssetInventory` | present in MacOSX27.0 SDK |
| `FoundationModels.framework` | present |
| `ScreenCaptureKit.framework` | present |
| `EventKit.framework` | present |
| Ollama | installed, `llama3.2:3b` |

Verified by grepping `.swiftinterface` files in the SDK. **Runtime behaviour, on-disk model
asset availability and real accuracy are untested.** Phase 0 exists to test them.

### Third-party dependency

[FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache-2.0, Swift, CoreML, ANE).
Verified to exist and to ship: Parakeet TDT batch ASR, Parakeet EOU (120m) streaming ASR with
end-of-utterance detection, speaker diarization (streaming and offline), speaker embedding
extraction, Silero VAD, and inverse text normalization. SPM, `from: "0.15.7"`.

**Resolved and inspected on 15 September 2026 at version 0.15.7**, which also pulls a 49 MB
binary xcframework (`NemoTextProcessing`) for inverse text normalization. Two findings from
reading the resolved source rather than the published docs:

- The docs show `transcribe(_:source:)`. That parameter no longer exists. The real signature is
  `transcribe(_:decoderState: inout TdtDecoderState, language:)`, with overloads for
  `[Float]`, `AVAudioPCMBuffer` and `URL`.
- `AsrModelVersion.v2` is **English-only and more accurate on English long-form** than the
  multilingual `.v3`, which covers 25 European languages. `.v2` is therefore the default for
  dictation, and `.v3` is the setting for anyone dictating in another language.

**Correction recorded:** Parakeet is the ASR model. It does not do diarization. FluidAudio's
diarization is a separate model pipeline (Sortformer for streaming, segmentation plus speaker
embedding plus clustering for offline). Both are used here, for different jobs.

There are open-source precedents in FluidAudio's showcase for every risky part of this build:
Muesli and Logue (mic plus system audio with diarization), Parakey and Presspeech (MIT
push-to-talk at roughly 100 ms), echo99 (dual-track mic and system capture), and MimicScribe
(Parakeet plus diarization plus an MCP server plus meeting search). These are reference
material for Phase 0 spikes.

---

## 3. Architecture

One Swift workspace. Eleven local SPM packages, consumed by two targets: the `Murmur.app`
bundle and the `murmur-mcp` command-line executable. Apple silicon only, macOS 27+.

```
Murmur.app ──┬── MurmurUI          pill panel, meetings window, menu bar, settings, onboarding
             ├── HotkeyEngine      global hold-to-talk key capture
             ├── AudioCapture      mic + system audio, dual track
             ├── SpeechCore        Transcriber protocol
             ├── Diarization       Diarizer protocol
             ├── Refinery          dictation cleanup
             ├── Intelligence      Summarizer protocol
             ├── TextInjection     text to cursor
             ├── CalendarKit       Google Calendar OAuth + events
             └── Vault             Markdown folder, index cache
                       │
murmur-mcp (CLI) ──────┴── reads Vault directly; Unix socket to app for live data
```

Each package is independently testable and has one job. No package depends on `MurmurUI`.

### 3.1 SpeechCore

```swift
protocol Transcriber {
    func transcribe(_ audio: AudioBuffer) async throws -> Transcript   // batch
    func stream(_ audio: AsyncStream<AudioBuffer>) -> AsyncStream<TranscriptDelta>
    var supportedLocales: Set<Locale> { get }
}
```

Three implementations:

| Implementation | Model | Used for |
|---|---|---|
| `ParakeetBatchTranscriber` | Parakeet TDT v3 (0.6b) | dictation takes, meeting final pass |
| `ParakeetStreamingTranscriber` | Parakeet EOU (120m) | live meeting transcript, optional pill preview |
| `AppleTranscriber` | `SpeechAnalyzer` + `SpeechTranscriber` | fallback, and locales Parakeet lacks |

Parakeet TDT v3 covers 25 European languages plus Japanese. Parakeet EOU is English only.
Apple's covers roughly 99 locales. `AppleTranscriber` is therefore not dead weight: it is the
path for any language Parakeet does not handle, and the zero-download fallback if model fetch
fails.

Default routing: dictation uses `ParakeetBatchTranscriber` on key release. A short take
transcribes fast enough that batch is both simpler and more accurate than streaming. Meetings
use `ParakeetStreamingTranscriber` for the live view, then re-run `ParakeetBatchTranscriber`
over the full recording at meeting end to produce the saved transcript.

### 3.2 AudioCapture

Two sources, captured as **separate tracks** and never mixed before transcription.

- `MicCapture` — `AVAudioEngine` input tap, 16 kHz mono for the models, plus a 44.1 kHz AAC
  write for playback.
- `SystemAudioCapture` — `ScreenCaptureKit` `SCStream` configured audio-only.

Dual-track capture is the key decision. It means the "who is speaking" problem splits in two:
the mic track is always Isaac, and diarization only has to separate the remote participants on
the system track. That is free, perfectly accurate for the half that matters most, and it
materially reduces what the diarizer can get wrong.

Both tracks are written to disk as the meeting runs, so a crash does not lose the recording.

### 3.3 Diarization

```swift
protocol Diarizer {
    func diarize(_ audio: AudioFile, hint: SpeakerHint) async throws -> [SpeakerTurn]
}
```

- `FluidDiarizer` — FluidAudio's offline pipeline, run post-meeting over the **system track
  only**. Offline clustering is more accurate than streaming and the meeting is over, so
  latency does not matter.
- `SortformerStreamingDiarizer` — optional, for live speaker labels during the meeting.
  Phase 9, only if the live transcript reads badly without it.
- `SpeakerHint` carries the mic-track identity (Isaac) and the Google Calendar attendee list,
  so turns can be named rather than labelled Speaker 1 and Speaker 2 where confidence allows.

Naming is best-effort and always falls back to `Speaker N`. It never guesses a name it cannot
support.

### 3.4 TextInjection

The part most likely to be fiddly, so it is isolated and has a fallback chain.

1. **Primary:** `CGEventKeyboardSetUnicodeString` synthesis. Never touches the pasteboard.
2. **Fallback:** pasteboard write plus synthesized Cmd-V, with the previous pasteboard contents
   saved and restored.

Guards, checked before every insertion:

- `IsSecureEventInputEnabled()` — if true, abort, keep the take, and tell the user which app
  turned it on. Do not fail silently.
- Focused element role via `AXUIElement` — skip `AXSecureTextField`.
- App blocklist by bundle identifier, from Settings.

When insertion is refused for any reason, the text stays in the pill with a copy button rather
than being lost.

### 3.5 Refinery

Two passes, deterministic first.

**Pass 1, rules.** No model, fully predictable, fast:
filler removal (`um`, `uh`, stutters), spoken punctuation (`comma` to `,`), inverse text
normalization via FluidAudio's ITN (`two hundred` to `200`), personal dictionary substitution,
and snippet expansion by spoken cue.

**Pass 2, model.** Via `Intelligence`, only for what rules cannot do: backtrack corrections
("let's meet at 2, actually 3" becomes "3"), list formatting from spoken numbering, and tone
shaping per app.

Styles resolve from the frontmost bundle identifier. A `Style` maps a bundle ID or a glob to a
prompt fragment: formal in Pages, terse in Terminal, conversational in Messages.

Pass 2 is skippable per style, and off entirely if the Intelligence backend is unavailable.
Dictation must never fail because a model is missing. Pass 1 output is always usable text.

### 3.6 Intelligence

```swift
protocol Summarizer {
    func complete(_ prompt: Prompt) async throws -> String
    var availability: Availability { get }
}
```

| Backend | Notes |
|---|---|
| `FoundationModelsBackend` | default. On-device, zero setup, zero cost. Check `SystemLanguageModel.availability` before use. |
| `OllamaBackend` | detected if the daemon responds on `localhost:11434`. Lets a much larger model run locally; 32 GB fits a 30B class model. |
| `RemoteAPIBackend` | explicit opt-in, key in Keychain. Off by default. |

Apple's on-device model has a small context window, so long transcripts use **map-reduce**:
chunk the transcript on speaker-turn boundaries, summarize each chunk, then summarize the
summaries. Decisions and action items are extracted per chunk and merged, because those are the
items most damaged by a lossy single-pass summary. Aside's own site reports that a local model
misassigned owners and altered a decision, which is exactly the failure map-reduce plus the
pluggable backend is here to mitigate.

### 3.7 Vault

The Markdown folder is the single source of truth. There is no database of record. A SQLite
FTS5 index lives at `.murmur/index.sqlite` purely as a search cache, is rebuildable from the
files, and deleting it is always safe.

Folder access is persisted with a **security-scoped bookmark** so it survives restarts.

```
~/Documents/Murmur/
  meetings/2026/09/2026-09-15-launch-planning.md
  audio/2026-09-15-launch-planning.mic.m4a
  audio/2026-09-15-launch-planning.system.m4a
  dictation/2026-09-15.md
  templates/minutes.md
  .murmur/index.sqlite
  README.md
  .gitignore          # ignores .murmur/ and optionally audio/
```

#### Meeting note format

```markdown
---
type: meeting
id: 2026-09-15-launch-planning
title: Launch planning
date: 2026-09-15T13:50:00-04:00
duration: 1980
participants: [Isaac Winters, Sam Reyes]
tags: [acme, launch]
source: system+mic
template: minutes
audio:
  mic: ./audio/2026-09-15-launch-planning.mic.m4a
  system: ./audio/2026-09-15-launch-planning.system.m4a
calendar_event: <google event id>
transcriber: fluidaudio.parakeet-tdt-v3
diarizer: fluidaudio.offline
summarizer: apple.foundationmodels
---

## Summary

## Key points
- ...

## Decisions
- **Launch pinned to the 14th.** > "hold it this time" [07:48]

## Action items
- [ ] Pricing page live before Friday, Isaac [04:12]

## Open questions
- ...

## My notes
- [01:58] 20 min hard stop

## Transcript
**[00:12] Isaac:** Right, everyone is here.
**[00:19] Sam Reyes:** The build has been on staging since Monday.
```

Timestamps in decisions, action items and notes are links back into the audio. The detail view
turns them into seek controls.

#### Dictation log format

One file per day, appended.

```markdown
---
type: dictation
date: 2026-09-15
---

## 15:42 · Mail
Move Thursday to 3 and send Sam the deck.

## 15:47 · Terminal
git commit -m "tighten the export path"
```

Every take is logged, including ones that were not inserted. This is the recovery path when
injection is blocked.

### 3.8 CalendarKit

Google Calendar over OAuth 2.0, installed-app flow.

- `ASWebAuthenticationSession` with **PKCE** and a loopback redirect on `http://127.0.0.1:<port>`.
- Scope: `https://www.googleapis.com/auth/calendar.readonly`. Read-only, never writes.
- Refresh token in Keychain. Access token in memory only.
- Polls the next 24 hours every 5 minutes; backs off on error.
- Extracts conference links (Meet, Zoom, Teams) from `conferenceData` and the location field,
  and the attendee list for speaker naming.

**Prerequisite that requires Isaac, not code:** a Google Cloud Console project with the
Calendar API enabled and an OAuth client of type "Desktop app". Phase 6 is blocked until that
client ID exists.

### 3.9 MCPServer

A separate `murmur-mcp` executable, stdio transport, registered with Claude Code and other
clients. Two data paths.

**Vault path.** Always available, reads Markdown directly, works with the app closed.

| Tool | Returns |
|---|---|
| `list_meetings` | id, title, date, duration, tags, summary line |
| `search_meetings` | FTS5 search across transcripts and notes |
| `get_meeting` | full note, frontmatter parsed |
| `get_transcript` | timestamped, speaker-labelled transcript |
| `list_dictations` | dictation log entries for a date range |

**Live path.** Only when the app is running and live access is toggled on. Unix domain socket
at `~/.murmur/live.sock`.

| Tool | Returns |
|---|---|
| `current_meeting` | id, title, elapsed, whether recording |
| `live_transcript` | transcript deltas since a given timestamp |

Live access is **off by default**, requires an explicit toggle in Settings, and while any
client holds it the pill shows a visible chip. The socket is mode `0600`. If the app is not
running or the toggle is off, live tools return a clear "not available" rather than an error.

---

## 4. UI

Reference frames from Aside, extracted from the supplied recording, are in
`docs/design/reference/`. The pill spec below is read off those frames.

### 4.1 The pill

An `NSPanel`, `.nonactivatingPanel`, floating window level,
`collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`, ignoring mouse events when
idle. **Anchored bottom-centre of the active screen.** No notch UI anywhere in this app.

One component serves both dictation and meeting recording.

**Anatomy.** Fixed height, capsule shape, animated width.

| Slot | Content |
|---|---|
| Left | status dot (red = capturing, grey = idle or settled), **or** an X cancel button in latched mode |
| Centre | live waveform, **or** the transcribed text |
| Right | empty while listening, a copy button when showing text, **or** a filled commit button in latched mode |

**States.**

1. `hidden` — nothing scheduled, nothing held.
2. `listening` — red dot, live waveform. Hold-to-talk active.
3. `latched` — X on the left, waveform, commit check on the right. Entered by double-tapping
   the key. Stays open until committed or cancelled.
4. `transcribing` — waveform settles, brief indeterminate state.
5. `settled` — grey dot, the resulting text, copy button. Fades after a few seconds, or
   persists if injection was refused.
6. `recording` — meeting mode. Red dot, waveform, elapsed time, stop control, and the agent
   chip when MCP live access is held.
7. `error` — the reason in text, and the take preserved with a copy button.

**Waveform.** Seven to eight vertical bars, rounded caps, pure white, evenly spaced. It is a
**scrolling amplitude history**, not a static equalizer: new samples enter at one edge and push
older ones across, which is why the tall region moves between frames in the reference. Bars
collapse toward small dots during silence and grow toward full height on speech. Driven by RMS
from the audio tap, rendered in a SwiftUI `Canvas` at 60 fps, with Metal held in reserve if
`Canvas` cannot hold frame rate.

**Interaction.** Click the waveform to stop and commit. Hover expands the pill to reveal
elapsed time and controls. In latched mode, X discards and the check commits. The copy button
puts the settled text on the pasteboard.

**Motion.** Width animates on state change. Waveform and text cross-fade rather than cutting,
which the reference confirms: one captured frame shows both at partial opacity mid-transition.

**Palette.** Dark regardless of system appearance.

| Token | Value |
|---|---|
| pill background | `#0F0F0F` |
| pill border | `#2A2A2A`, hairline |
| capture dot | `#FF3B30` |
| idle dot | `#7A7A7A` |
| waveform | `#FFFFFF` |
| secondary button fill | `#3A3A3A` |
| commit button fill | `#FFFFFF`, glyph `#000000` |
| text | `#FFFFFF`, system font, medium |

Cancel shows a red ring on hover. Commit dims on press.

### 4.2 Meetings window

Three columns.

- **Sidebar.** Upcoming (Google Calendar, with Join and Record), then Library grouped Today /
  Yesterday / This month, then Tags.
- **List.** Meeting rows: title, time, one-line summary, tag pills.
- **Detail.** Tabs for Transcript, Notes and Chat. Audio scrubber across the bottom. Clicking
  any transcript line seeks the audio. A template picker offering Minutes, Brief, Client call,
  Interview, 1:1, Standup, Retro, Decision, plus custom templates read from `templates/`.

While recording, the detail pane goes live: streaming transcript on the left, a timestamped
personal notes pane that accepts pasted screenshots, and a chat grounded in what has been said
so far.

Empty states are empty. Nothing scheduled means nothing shown.

### 4.3 Menu bar

Next meeting with a countdown, Join, Record, a dictation enable toggle, Open Library, Settings.

### 4.4 Settings

Tabs: General, Dictation (key, blocklist, dictionary, snippets, styles), Meetings (vault
folder, templates, calendar), Intelligence (backend picker, model choice), Agents (MCP enable,
live access toggle), and **Setup** (see below).

---

## 5. Onboarding

A window shown on first launch, resumable, and every step skippable except the first two.
Each step detects existing state and shows a green check rather than asking again.

| # | Step | Mechanism | Required |
|---|---|---|---|
| 0 | Welcome | One screen: what Murmur does, where files go, what never leaves the Mac | — |
| 1 | Microphone | `AVCaptureDevice.requestAccess(for: .audio)` | yes |
| 2 | Accessibility | `AXIsProcessTrustedWithOptions` with the prompt option, then deep-link | for dictation |
| 3 | Screen Recording | `SCShareableContent` probe, then deep-link | for meetings |
| 4 | Models | FluidAudio fetches Parakeet TDT v3, Parakeet EOU, diarization and VAD from HuggingFace. Progress, per-model size, running total, resumable, backgroundable | yes |
| 5 | Storage folder | `NSOpenPanel`, default `~/Documents/Murmur`. Creates the tree, writes `README.md` and `.gitignore`, persists a security-scoped bookmark | yes |
| 6 | Hotkey and live test | Pick the key, then "hold it and say anything". Types the result into a field in the onboarding window itself | yes |
| 7 | Google Calendar | `ASWebAuthenticationSession`, PKCE, loopback. Shows the account once connected | no |
| 8 | Intelligence | Apple on-device preselected. Ollama offered if the daemon answers. BYO key field, collapsed | no |
| 9 | Done | Summary of what is on and what was skipped, link to Settings > Setup | — |

**Step 6 is the most valuable screen in the app.** Holding the key and seeing text appear
validates hotkey capture, microphone, model load, transcription, refinement and text injection
in a single action. If that screen works, dictation works.

**Permissions that cannot be granted from code.** Accessibility and Screen Recording can only
be deep-linked, then polled:

```
x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility
x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture
```

Re-check on `NSApplication.didBecomeActiveNotification` and on a timer while the step is
showing. Screen Recording may need an app relaunch on first grant; the step says so and offers
a Relaunch button rather than appearing broken.

**Settings > Setup** is the same checklist, permanently available, re-verified on every launch.
This exists because a macOS update can silently drop Accessibility, at which point the hotkey
does nothing and the cause is invisible. Aside documents this exact failure. When Murmur
detects the hotkey firing with Accessibility revoked, it says so in the pill.

---

## 6. Phases

| Phase | Deliverable | Exit criterion |
|---|---|---|
| **0** | Spikes | All five unknowns resolved, written up, throwaway code discarded |
| **1** | Dictation MVP | Hold key, speak, release, text lands in TextEdit |
| **2** | Vault | Dictation log written and read back, round-trip stable |
| **3** | Refinery | Dictionary, snippets, styles, ITN working |
| **4** | Meeting capture | Dual-track record, both files on disk, transcript produced |
| **5** | Diarization | System track split into speakers, mic track labelled Isaac |
| **6** | Meetings window | Library, detail, scrubber, click-to-seek |
| **7** | Calendar | Upcoming list, join links, attendee names into diarization |
| **8** | Intelligence | Summaries, action items, chat, map-reduce over long transcripts |
| **9** | MCP server | Vault tools plus gated live tools, working in Claude Code |
| **10** | Onboarding | Full first-run flow and the Setup health panel |
| **11** | Polish | WER benchmark against Aside's published 9.9%, motion, error states |

### Phase 0 spikes, in priority order

1. **`fn` key interception.** `CGEventTap` on `.flagsChanged` watching `.maskSecondaryFn`.
   Highest risk, lowest cost to test. Parakey and Presspeech are MIT-licensed references.
2. **Text injection across five real apps.** Chrome, Slack, Terminal, Xcode, Notes. Confirms
   the Unicode-synthesis path works where it matters, and finds which apps need the fallback.
3. **FluidAudio Parakeet round trip.** Model download, load, transcribe a fixture, measure
   latency on M4.
4. **ScreenCaptureKit audio-only capture** alongside a simultaneous mic tap. Confirms the two
   can run together and stay in sync.
5. **FoundationModels quality.** Feed a real 40-minute transcript through map-reduce and judge
   the decisions and action items by hand against the source.

Spike output is a written finding per item. Any code is labelled throwaway and deleted.

---

## 7. Testing

| Package | Approach |
|---|---|
| `SpeechCore` | Fixture audio to expected transcript. WER scored against a hand-corrected reference, using Aside's published method so the numbers are directly comparable. |
| `Vault` | Property-based round trip: note to Markdown to note. Frontmatter parse and serialize. Index rebuild from files. |
| `Refinery` | Golden-file tests for the rules pass. Snapshot tests for the model pass, tolerant of wording, strict on structure. |
| `TextInjection` | Integration harness: a test app with a text field, assert on what arrives. Guard logic unit-tested with a faked secure-input state. |
| `Diarization` | Fixture multi-speaker audio with a hand-labelled reference. Diarization error rate scored. |
| `CalendarKit` | Mocked Google responses. OAuth flow tested against a local loopback stub. |
| `MCPServer` | Protocol conformance against a fixture vault. Live tools asserted to refuse when the toggle is off. |
| `Intelligence` | Backend selection and fallback logic unit-tested with fakes. Real model output is judged by hand, not asserted. |

TDD applies from Phase 1 onward. Phase 0 is explicitly exempt: spikes are throwaway.

---

## 8. Risks

| # | Risk | Mitigation |
|---|---|---|
| 1 | `fn` is not a standard modifier and macOS may reserve it | Spike first. Right Cmd, right Option, F13 and F5 all supported from Phase 1. |
| 2 | FoundationModels context window too small for long transcripts | Map-reduce on speaker-turn boundaries. Pluggable backend means Ollama with a 30B model is a config change. |
| 3 | Secure input enabled globally by another app breaks dictation everywhere | Detect and report which app did it. Never fail silently. Take preserved in the pill. |
| 4 | Diarization accuracy on 4+ speaker calls | Dual-track capture removes the largest error class for free. Calendar attendees improve naming. Falls back to `Speaker N` rather than guessing. |
| 5 | Model download is large and depends on HuggingFace | Resumable, backgroundable, and `AppleTranscriber` works with zero downloads as a fallback. |
| 6 | Google Cloud Console OAuth client is a manual prerequisite | Phase 6 is late and independent. Everything before it ships without a calendar. |
| 7 | Screen Recording grant may require relaunch | Onboarding step handles it explicitly with a Relaunch button. |

---

## 9. Decisions on record

| Decision | Choice | Rationale |
|---|---|---|
| Scope | Dictation and meetings, full clone | Chosen 15 Sep 2026 |
| Summarization | Pluggable, Apple on-device default | Keeps the fully-local claim, allows escape to a bigger model |
| Audience | Isaac, this Mac | No signing, licensing, onboarding-for-strangers, or update infrastructure |
| Calendar | Google API with OAuth, not EventKit | No Calendar.app dependency, richer conference and attendee metadata |
| Notch UI | Rejected | Floating bottom-anchored pill only |
| ASR | FluidAudio Parakeet, Apple as fallback | Parakeet is what comparable local Mac apps use; Apple covers the long tail of locales |
| Diarization | FluidAudio offline, on the system track only | Dual-track capture makes the mic side exact for free |
| Storage | Markdown files, SQLite as cache only | The file is the artefact, not a copy of one |
