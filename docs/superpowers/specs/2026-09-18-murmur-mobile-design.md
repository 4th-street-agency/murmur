# Murmur for iPhone: design

A lightweight peer to the desktop app, for taking notes in a room with people.

## 1. What it is, and what it is not

One feature: the notetaker. Open it, start a note, record, get a transcript and a summary.
Nothing else from the desktop crosses over.

### Not in scope

- **Dictation.** iOS has no global hotkey and no way to type into another app's cursor. The
  feature does not exist on this platform, and a button that dictates into Murmur itself is
  not the same product.
- **System audio capture.** `AudioHardwareCreateProcessTap` is macOS only. The phone is for
  in-person meetings, where the microphone is the whole room anyway.
- **Calendar, dictionary, snippets, statistics.** All are desktop concerns. The phone is
  opened in a hurry.
- **An account.** See §3.

## 2. What the phone can actually do

Verified before this document was written, rather than assumed:

| Question | Answer |
|---|---|
| Does Parakeet run on iOS? | Yes. FluidAudio supports iOS 17+, and the Parakeet path carries explicit iOS availability. The phone transcribes with the same model as the desktop, not a fallback. |
| Can it summarise on-device? | Yes on an iPhone 15 Pro or newer. The target device is a 17 Pro, so Foundation Models is available and the summary is written on the phone. |

Both remain **spikes to confirm on the real device** before the plan is trusted: a model that
loads on a Mac is not proof of a model that loads in an iPhone's memory budget. See §6.

## 3. Sync: a folder, not a service

**Murmur will not have an account.** The vault is already a folder of Markdown files, and the
desktop already lets the user choose where it lives. Both apps point at the same synced
folder and the problem is solved by something the user already runs.

This is not a shortcut. An account plus storage plus a sync protocol would be the largest
piece of work in the project, it is a permanent obligation rather than a task, and it would
put meeting transcripts on a server. The product's whole claim is that it does not do that.

### How a folder is reached on iOS

The phone cannot simply open `~/Documents/Murmur`. It asks for the folder once and remembers
it:

1. `fileImporter` with `.folder`, so the user picks their synced folder wherever it lives:
   iCloud Drive, Dropbox, Syncthing, a Git working copy.
2. The chosen URL is kept as a **security-scoped bookmark** in the settings document, and
   resolved with `startAccessingSecurityScopedResource()` around every read and write.
3. The app also exposes its own container (`UIFileSharingEnabled`,
   `LSSupportsOpeningDocumentsInPlace`) so a user who would rather sync the app's own folder
   can do that instead.

### Conflicts

Two devices writing one note produce a conflict copy in every file-sync system. Two things
make it rare rather than solved:

- Note filenames already carry a timestamp. They gain a short device suffix, so a note made
  on the phone and one made on the Mac cannot collide even if started in the same minute.
- A note is edited on the device that made it. Nothing in either app encourages editing the
  same note in two places.

A conflict copy left by the sync provider is the user's to resolve, in the folder, with the
tools they already use. Murmur does not hide it.

## 4. Structure

The packages are already separated, so most of this is a platform floor change rather than
new code.

| Package | On iOS |
|---|---|
| `MurmurCore` | as-is |
| `Refinery` | as-is |
| `SpeechCore` | as-is, Parakeet via FluidAudio |
| `Intelligence` | as-is, Foundation Models |
| `Vault` | as-is, plus security-scoped access around reads and writes |
| `SettingsKit` | as-is, a smaller document |
| `AudioCapture` | **partially.** `MicRecorder` ports. `SystemAudioRecorder` is macOS only and stays behind `#if os(macOS)`. |
| `MediaControl`, `TextInjection`, `HotkeyEngine`, `CalendarKit` | not built for iOS |

New: an `App-iOS` target. Nothing in the shared packages learns that a phone exists beyond
the `#if os(macOS)` around the system tap.

## 5. Screens

Three, because the app is opened in a hurry.

1. **Notes.** A list, newest first, and one large button to start a new one. The template
   picker sits under a long press rather than in the way.
2. **Note.** Title, a segmented control for Thoughts / Transcript / Summary, and a record
   button large enough to hit without looking. Recording continues while the screen is off,
   which needs the audio background mode.
3. **Settings.** The folder, the microphone, and whether filler words are removed. Nothing
   else.

The record button's state has to be obvious from across a table: a phone that quietly stopped
recording halfway through a meeting is worse than one that never started.

## 6. What to verify before building

In this order, because each one can invalidate what follows:

1. **Parakeet loads and transcribes on a real iPhone.** Model size, memory, and time to first
   transcript. A simulator proves nothing here.
2. **Foundation Models answers on the device.** Availability is a runtime property, not a
   model number.
3. **A security-scoped bookmark survives a relaunch and writes through to the user's actual
   sync provider.** Third-party file providers vary, and a bookmark that resolves but cannot
   write is the failure that would waste the most time later.
4. **Recording survives the screen locking**, which is what a meeting actually looks like.

### What the first build answered, 2026-09-21

Measured on the iPhone 17 Pro simulator, which settles less than a device would but more
than reading did.

| Spike | Result |
|---|---|
| 1. Parakeet on iOS | **Loads.** Downloaded and memory-mapped all five components: Encoder, Decoder, JointDecision, Preprocessor and the vocabulary. Transcription of real speech is still unmeasured. |
| 2. Foundation Models | **Not answerable here.** The simulator has no model catalog at all: `com.apple.UnifiedAssetFramework Code=5000, there are no underlying assets`. |
| 3. Bookmarks | Not yet exercised. |
| 4. Screen lock | Not yet exercised. The background audio mode is declared. |

Spike 2 produced a finding worth keeping whatever the platform:
**`SystemLanguageModel.default.availability` is not a predicate for whether generation will
succeed.** It reported `.available` while every request failed. The summariser no longer
treats the availability check as sufficient, and says what to do when generation fails.


## 7. Risks

| Risk | What it means |
|---|---|
| The model is too heavy for a phone under memory pressure | Parakeet is 451MB. If it fails when another app is resident, the fallback is `SFSpeechRecognizer` on-device, which is worse but present. |
| A file provider that will not accept writes | Fall back to the app's own container and let the user sync that instead. |
| Downloading 451MB on cellular | The download is gated to Wi-Fi and asks first. |
| Recording stops when the screen locks | The audio background mode is required, and this is verified rather than assumed. |
| Distribution | Running on the user's own phone needs a development profile; anything beyond that needs TestFlight. This is a setup cost, not a code one, and it comes first. |
