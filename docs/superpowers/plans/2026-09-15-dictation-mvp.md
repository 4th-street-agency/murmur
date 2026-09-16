# Murmur Dictation MVP Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Hold a key anywhere on macOS, speak, release, and cleaned-up text is typed at the cursor in whatever app is frontmost, with every take logged to a Markdown file.

**Architecture:** A Swift package of small, focused library targets consumed by a menu-bar-only `.app`. Every OS-touching component is split into a pure decision core (unit tested) and a thin shell that talks to the system (verified by spike and by hand). Transcription runs on-device through FluidAudio's Parakeet TDT models on the Apple Neural Engine.

**Tech Stack:** Swift 6.4, Swift Testing, SwiftUI, AppKit (`NSPanel`), AVFoundation, ApplicationServices (`CGEventTap`, `AXUIElement`), FluidAudio 0.15.7, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-09-15-murmur-design.md`

## Scope note

The spec covers six independent subsystems across twelve phases. Per the writing-plans scope
check it is split into separate plans, each producing working software on its own:

| Plan | Covers | Spec phases |
|---|---|---|
| **1. Dictation MVP** (this document) | Hold key, speak, text lands, take logged | 0, 1, 2 |
| 2. Refinery | Dictionary, snippets, per-app styles, ITN | 3 |
| 3. Meeting capture | Dual-track record, diarization, meeting notes | 4, 5 |
| 4. Meetings UI and Calendar | Library window, scrubber, Google Calendar | 6, 7 |
| 5. Intelligence and MCP | Summaries, chat, MCP server | 8, 9 |
| 6. Onboarding and polish | First-run flow, Setup health panel, benchmark | 10, 11 |

Plan 1 ends with a dictation tool that is genuinely useful every day. Nothing in it is
throwaway except the three spikes, which are explicitly labelled.

---

## Global Constraints

Every task's requirements implicitly include this section.

- **Platform floor:** macOS 26.0. Apple silicon only. Target machine runs macOS 27.0 on an M4.
- **Toolchain:** Swift 6.4 (Xcode 27.0). Swift 6 language mode, strict concurrency on.
- **Test framework:** Swift Testing (`import Testing`, `@Test`, `#expect`). Not XCTest.
- **Dependency:** `https://github.com/FluidInference/FluidAudio.git` from `"0.15.7"`. This is the only third-party dependency in Plan 1.
- **No App Sandbox.** Sandboxing blocks `CGEventTap` and Accessibility. The app is unsandboxed by design; it is a personal tool and is never distributed.
- **Signing:** a stable self-signed certificate, not ad-hoc. See Task 1, Step 7. macOS ties Accessibility grants to the code signature, so a signature that changes every build causes the permission to be silently dropped.
- **Vault root:** `~/Documents/Murmur`, overridable. Created if absent.
- **Model:** `AsrModelVersion.v2` (English-only). Verified more accurate on English long-form than the multilingual `.v3`. Locale support beyond English is Plan 2 or later.
- **Network:** only for the one-time model download. No runtime network calls anywhere in Plan 1.
- **Pure/shell split:** any type that calls a system API must have its decision logic in a separate, dependency-free type. Tests target the pure type.

### Verified FluidAudio 0.15.7 API

Read out of the resolved package source on 15 September 2026, not from the published docs,
which are stale (they show a `source:` parameter that no longer exists).

```swift
import FluidAudio

let models = try await AsrModels.downloadAndLoad(version: .v2)
let manager = AsrManager(config: .default)
try await manager.loadModels(models)

var state = try TdtDecoderState()                       // public init(decoderLayers: Int = 2) throws
let result = try await manager.transcribe(samples, decoderState: &state)

// ASRResult fields: text: String, confidence: Float, duration: TimeInterval,
//                   processingTime: TimeInterval, tokenTimings: [TokenTiming]?

let converter = AudioConverter()                         // public init(targetFormat: AVAudioFormat? = nil, debug: Bool = false)
let samples: [Float] = try converter.resampleBuffer(pcmBuffer)   // AVAudioPCMBuffer -> 16 kHz mono Float
let fromFile: [Float] = try converter.resampleAudioFile(url)
```

`transcribe` has three overloads, all taking `decoderState: inout TdtDecoderState`:
`([Float], ...)`, `(AVAudioPCMBuffer, ...)`, `(URL, ...)`.

**Never hand-parse audio bytes.** Always convert through `AudioConverter`. FluidAudio's own
docs warn that manually decoded buffers produce empty transcripts even when models load fine.

---

## File Structure

```
murmur/
  Package.swift                          all library targets + tests
  project.yml                            XcodeGen input for the .app
  App/
    Info.plist                           usage strings, LSUIElement
    Murmur.entitlements                  no sandbox
    MurmurApp.swift                      @main, menu bar, wiring
  Sources/
    MurmurCore/                          shared value types, no dependencies
      DictationTake.swift
      AudioSamples.swift
      MurmurError.swift
    SpeechCore/
      Transcriber.swift                  protocol + Transcription result type
      ParakeetTranscriber.swift          shell: wraps FluidAudio
      FakeTranscriber.swift              test double, shipped in the target
    AudioCapture/
      AudioLevelMeter.swift              pure: [Float] -> normalized level
      MicRecorder.swift                  shell: AVAudioEngine
    TextInjection/
      InjectionGuard.swift               pure: context -> Decision
      TextInjector.swift                 protocol
      CGEventInjector.swift              shell: CGEvent + AX
    HotkeyEngine/
      HotkeyStateMachine.swift           pure: raw events -> HotkeyAction
      HotkeyKey.swift                    which key, and its modifier mask
      EventTapHotkeySource.swift         shell: CGEventTap
    Vault/
      DictationLogFormatter.swift        pure: takes -> Markdown
      VaultLocator.swift                 pure: date -> relative path
      VaultWriter.swift                  shell: FileManager
    MurmurUI/
      WaveformBuffer.swift               pure: scrolling amplitude ring buffer
      PillState.swift                    pure: state enum + transitions
      WaveformView.swift                 SwiftUI Canvas
      PillView.swift                     SwiftUI
      PillPanel.swift                    shell: NSPanel
    Dictation/
      DictationController.swift          orchestrates the whole flow
  Tests/
    MurmurCoreTests/ SpeechCoreTests/ AudioCaptureTests/
    TextInjectionTests/ HotkeyEngineTests/ VaultTests/
    MurmurUITests/ DictationTests/
  Spikes/                                throwaway, deleted at end of Task 4
  docs/spikes/                           findings, kept
```

Each library target has exactly one responsibility and no target imports `MurmurUI`.
`Dictation` is the only target that knows about more than two others.

---

## Task 1: Project scaffold

**Files:**
- Create: `Package.swift`
- Create: `project.yml`
- Create: `App/Info.plist`
- Create: `App/Murmur.entitlements`
- Create: `App/MurmurApp.swift`
- Create: `Sources/MurmurCore/MurmurError.swift`
- Test: `Tests/MurmurCoreTests/ScaffoldTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces: a buildable package with target `MurmurCore` exporting `enum MurmurError: Error`, and a launchable `Murmur.app`.

- [ ] **Step 1: Write the failing test**

`Tests/MurmurCoreTests/ScaffoldTests.swift`:

```swift
import Testing
@testable import MurmurCore

@Test func murmurErrorCarriesAReason() {
    let error = MurmurError.transcriptionFailed(reason: "no models")
    #expect(error.reason == "no models")
}
```

- [ ] **Step 2: Create Package.swift**

```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MurmurKit",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "MurmurCore", targets: ["MurmurCore"]),
        .library(name: "SpeechCore", targets: ["SpeechCore"]),
        .library(name: "AudioCapture", targets: ["AudioCapture"]),
        .library(name: "TextInjection", targets: ["TextInjection"]),
        .library(name: "HotkeyEngine", targets: ["HotkeyEngine"]),
        .library(name: "Vault", targets: ["Vault"]),
        .library(name: "MurmurUI", targets: ["MurmurUI"]),
        .library(name: "Dictation", targets: ["Dictation"]),
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.15.7")
    ],
    targets: [
        .target(name: "MurmurCore"),
        .target(name: "SpeechCore", dependencies: [
            "MurmurCore", .product(name: "FluidAudio", package: "FluidAudio")
        ]),
        .target(name: "AudioCapture", dependencies: [
            "MurmurCore", .product(name: "FluidAudio", package: "FluidAudio")
        ]),
        .target(name: "TextInjection", dependencies: ["MurmurCore"]),
        .target(name: "HotkeyEngine", dependencies: ["MurmurCore"]),
        .target(name: "Vault", dependencies: ["MurmurCore"]),
        .target(name: "MurmurUI", dependencies: ["MurmurCore"]),
        .target(name: "Dictation", dependencies: [
            "MurmurCore", "SpeechCore", "AudioCapture",
            "TextInjection", "HotkeyEngine", "Vault", "MurmurUI",
        ]),
        .testTarget(name: "MurmurCoreTests", dependencies: ["MurmurCore"]),
        .testTarget(name: "SpeechCoreTests", dependencies: ["SpeechCore"]),
        .testTarget(name: "AudioCaptureTests", dependencies: ["AudioCapture"]),
        .testTarget(name: "TextInjectionTests", dependencies: ["TextInjection"]),
        .testTarget(name: "HotkeyEngineTests", dependencies: ["HotkeyEngine"]),
        .testTarget(name: "VaultTests", dependencies: ["Vault"]),
        .testTarget(name: "MurmurUITests", dependencies: ["MurmurUI"]),
        .testTarget(name: "DictationTests", dependencies: ["Dictation"]),
    ]
)
```

Create placeholder source files so every target compiles. **Every declared target needs a file,
test targets included.** A target with an empty directory produces a build warning on every
build until its real sources arrive, and the Global Constraints require pristine output.

```bash
for t in MurmurCore SpeechCore AudioCapture TextInjection HotkeyEngine Vault MurmurUI Dictation; do
  mkdir -p "Sources/$t" "Tests/${t}Tests"
  [ -f "Sources/$t/Placeholder.swift" ]       || echo "// placeholder" > "Sources/$t/Placeholder.swift"
  [ -f "Tests/${t}Tests/Placeholder.swift" ]  || echo "// placeholder" > "Tests/${t}Tests/Placeholder.swift"
done
```

Each later task deletes the placeholders for the targets it fills in, the same way Step 4
deletes `Sources/MurmurCore/Placeholder.swift`.

- [ ] **Step 3: Run the test to verify it fails**

Run: `swift test --filter murmurErrorCarriesAReason`
Expected: FAIL, `cannot find 'MurmurError' in scope`.

- [ ] **Step 4: Write the minimal implementation**

`Sources/MurmurCore/MurmurError.swift`:

```swift
import Foundation

public enum MurmurError: Error, Equatable, Sendable {
    case transcriptionFailed(reason: String)
    case captureFailed(reason: String)
    case injectionRefused(reason: String)
    case vaultUnavailable(reason: String)

    public var reason: String {
        switch self {
        case .transcriptionFailed(let r), .captureFailed(let r),
             .injectionRefused(let r), .vaultUnavailable(let r):
            return r
        }
    }
}
```

Delete `Sources/MurmurCore/Placeholder.swift`.

- [ ] **Step 5: Run the test to verify it passes**

Run: `swift test --filter murmurErrorCarriesAReason`
Expected: PASS.

- [ ] **Step 6: Create the app shell**

**`App/Info.plist` is generated, not written.** XcodeGen regenerates the file at `info.path`
from `project.yml`'s `info.properties` on every `xcodegen generate`. A hand-written plist at
that path is silently overwritten, which in an earlier run of this plan wiped `LSUIElement`,
the microphone usage string, and both version keys. So `project.yml` is the single source of
truth, the generated plist is git-ignored, and the content below is shown only so you can see
what `info.properties` produces.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>            <string>com.isaacwinters.murmur</string>
    <key>CFBundleName</key>                  <string>Murmur</string>
    <key>CFBundleShortVersionString</key>    <string>0.1.0</string>
    <key>CFBundleVersion</key>               <string>1</string>
    <key>LSMinimumSystemVersion</key>        <string>26.0</string>
    <key>LSUIElement</key>                   <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Murmur listens when you hold the dictation key, and turns what you say into text on this Mac.</string>
</dict>
</plist>
```

`App/Murmur.entitlements` (deliberately empty: no sandbox):

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict/>
</plist>
```

`project.yml`:

```yaml
name: Murmur
options:
  bundleIdPrefix: com.isaacwinters
  deploymentTarget:
    macOS: "26.0"
  createIntermediateGroups: true
packages:
  MurmurKit:
    path: .
targets:
  Murmur:
    type: application
    platform: macOS
    sources: [App]
    info:
      path: App/Info.plist
      properties:
        CFBundleShortVersionString: "0.1.0"
        LSMinimumSystemVersion: "26.0"
        LSUIElement: true
        NSMicrophoneUsageDescription: "Murmur listens when you hold the dictation key, and turns what you say into text on this Mac."
    entitlements:
      path: App/Murmur.entitlements
    dependencies:
      - package: MurmurKit
        product: Dictation
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.isaacwinters.murmur
        ENABLE_APP_SANDBOX: NO
        ENABLE_HARDENED_RUNTIME: NO
        SWIFT_VERSION: "6.0"
        MARKETING_VERSION: "0.1.0"
```

`App/MurmurApp.swift`:

```swift
import SwiftUI

@main
struct MurmurApp: App {
    var body: some Scene {
        MenuBarExtra("Murmur", systemImage: "waveform") {
            Text("Murmur 0.1.0")
            Divider()
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
```

- [ ] **Step 7: Create a stable signing identity**

This matters more than it looks. macOS ties Accessibility and Microphone grants to the code
signature. Ad-hoc signing produces a new identity on every build, so the grant is silently
dropped and the hotkey stops working with no visible cause.

Create a self-signed code-signing certificate once, by hand:

1. Open **Keychain Access**.
2. Menu: **Keychain Access > Certificate Assistant > Create a Certificate…**
3. Name: `Murmur Dev`. Identity Type: **Self Signed Root**. Certificate Type: **Code Signing**.
4. Create, and leave it in the **login** keychain.

Confirm it is visible to the toolchain:

```bash
security find-identity -v -p codesigning | grep "Murmur Dev"
```

Then add to `project.yml` under `settings.base`:

```yaml
        CODE_SIGN_IDENTITY: "Murmur Dev"
        CODE_SIGN_STYLE: Manual
        DEVELOPMENT_TEAM: ""
```

- [ ] **Step 8: Generate and build**

```bash
xcodegen generate
xcodebuild -project Murmur.xcodeproj -scheme Murmur -configuration Debug build
```

Expected: `BUILD SUCCEEDED`, and a waveform icon appears in the menu bar when the built app is
launched from `~/Library/Developer/Xcode/DerivedData/.../Murmur.app`.

- [ ] **Step 9: Commit**

Both entries below are XcodeGen output, not source.

```bash
cat >> .gitignore <<'EOF'
Murmur.xcodeproj/
App/Info.plist
EOF
git add Package.swift project.yml App/MurmurApp.swift App/Murmur.entitlements \
        Sources Tests Package.resolved .gitignore
git commit -m "feat: scaffold MurmurKit package and menu bar app shell"
```

`Package.resolved` is committed deliberately: it pins FluidAudio to the exact version the plan
was verified against.

---

## Task 2: Spike — FluidAudio round trip

**THROWAWAY.** Code written here is deleted in Task 4, Step 6. Only the findings document
survives. Do not write tests for spike code.

**Files:**
- Create: `Spikes/asr/main.swift` (deleted later)
- Create: `docs/spikes/001-fluidaudio.md` (kept)

**Interfaces:**
- Consumes: nothing.
- Produces: `docs/spikes/001-fluidaudio.md`, recording the exact working call sequence, the measured latency, and the on-disk model location. Task 6 reads this document.

- [ ] **Step 1: Write a fixture recording**

Record roughly 10 seconds of yourself speaking a known sentence:

```bash
mkdir -p Tests/Fixtures
say -o Tests/Fixtures/hello.aiff "The launch is pinned to the fourteenth and the pricing page ships Thursday."
afconvert -f WAVE -d LEI16@16000 -c 1 Tests/Fixtures/hello.aiff Tests/Fixtures/hello.wav
rm Tests/Fixtures/hello.aiff
```

Using `say` gives a deterministic fixture with a known reference string, which is what the
accuracy check needs. Record a real human sample too if you want a realistic latency number.

- [ ] **Step 2: Write the spike executable**

Add temporarily to `Package.swift` `products` and `targets`:

```swift
        .executable(name: "spike-asr", targets: ["SpikeASR"]),
```

```swift
        .executableTarget(name: "SpikeASR", dependencies: [
            .product(name: "FluidAudio", package: "FluidAudio")
        ], path: "Spikes/asr"),
```

`Spikes/asr/main.swift`:

```swift
import Foundation
import FluidAudio

let url = URL(fileURLWithPath: CommandLine.arguments[1])

let downloadStart = Date()
let models = try await AsrModels.downloadAndLoad(version: .v2)
print("model load: \(Date().timeIntervalSince(downloadStart))s")

let manager = AsrManager(config: .default)
try await manager.loadModels(models)

let converter = AudioConverter()
let samples = try converter.resampleAudioFile(url)
print("samples: \(samples.count) (\(Double(samples.count) / 16000.0)s of audio)")

var state = try TdtDecoderState()
let start = Date()
let result = try await manager.transcribe(samples, decoderState: &state)
let elapsed = Date().timeIntervalSince(start)

print("text: \(result.text)")
print("confidence: \(result.confidence)")
print("transcribe wall time: \(elapsed)s")
print("reported processingTime: \(result.processingTime)s")
print("real-time factor: \(result.duration / elapsed)x")
print("token timings: \(result.tokenTimings?.count ?? 0)")
```

- [ ] **Step 3: Run it**

```bash
swift run spike-asr Tests/Fixtures/hello.wav
```

Expected: the sentence comes back close to verbatim. First run downloads models and is slow.

- [ ] **Step 4: Find where the models landed**

```bash
find ~/Library -iname "*parakeet*" -maxdepth 6 2>/dev/null | head
du -sh "$(find ~/Library -iname "*parakeet*" -maxdepth 6 -type d 2>/dev/null | head -1)"
```

- [ ] **Step 5: Run it a second time**

```bash
swift run spike-asr Tests/Fixtures/hello.wav
```

This is the number that matters: warm model load plus transcribe. If warm load is slow, Task 6
must hold the manager alive across takes rather than constructing it per take.

- [ ] **Step 6: Write the findings**

`docs/spikes/001-fluidaudio.md`. Record, with real measured numbers, not estimates:

```markdown
# Spike 001: FluidAudio Parakeet round trip

Date: <date>. FluidAudio version: <from Package.resolved>. Machine: M4, 32 GB, macOS 27.0.

## Result
Worked / did not work: <which>

## Measured
- Cold model download and load: <n>s, <n> MB on disk at <path>
- Warm model load: <n>s
- Transcribe 10s fixture: <n>s wall, real-time factor <n>x
- Confidence: <n>
- Token timings returned: <yes/no, count>

## Transcript
Reference: The launch is pinned to the fourteenth and the pricing page ships Thursday.
Actual:    <what came back>

## Decisions this forces
- Manager lifetime: <per-take or long-lived, and why>
- Model version: <v2 confirmed, or changed and why>
- Anything in the plan's stated API that turned out wrong: <list>
```

- [ ] **Step 7: Commit the findings only**

```bash
git add docs/spikes/001-fluidaudio.md Tests/Fixtures/hello.wav
git commit -m "docs: spike 001 findings, FluidAudio Parakeet round trip"
```

---

## Task 3: Spike — fn key interception

**THROWAWAY.** Highest-risk unknown in the whole project, and the cheapest to resolve.

**Files:**
- Create: `Spikes/hotkey/main.swift` (deleted later)
- Create: `docs/spikes/002-hotkey.md` (kept)

**Interfaces:**
- Consumes: nothing.
- Produces: `docs/spikes/002-hotkey.md`, naming which keys are interceptable. Task 9 reads it to decide the default key.

- [ ] **Step 1: Write the spike**

Add temporarily to `Package.swift`:

```swift
        .executable(name: "spike-hotkey", targets: ["SpikeHotkey"]),
```
```swift
        .executableTarget(name: "SpikeHotkey", path: "Spikes/hotkey"),
```

`Spikes/hotkey/main.swift`:

```swift
import Cocoa

// Requires Accessibility. Grant it to the terminal running this, then rerun.
guard AXIsProcessTrustedWithOptions(
    [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
) else {
    print("Grant Accessibility to your terminal, then rerun.")
    exit(1)
}

let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)

let tap = CGEvent.tapCreate(
    tap: .cgSessionEventTap,
    place: .headInsertEventTap,
    options: .listenOnly,
    eventsOfInterest: CGEventMask(mask),
    callback: { _, type, event, _ in
        let flags = event.flags
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        print("type=\(type.rawValue) keycode=\(code) fn=\(flags.contains(.maskSecondaryFn)) "
            + "cmd=\(flags.contains(.maskCommand)) alt=\(flags.contains(.maskAlternate)) "
            + "raw=\(flags.rawValue)")
        return Unmanaged.passUnretained(event)
    },
    userInfo: nil
)

guard let tap else { print("tapCreate failed"); exit(1) }
let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)
print("Tap live. Press and hold: fn, right Cmd, right Option, F13, F5. Ctrl-C to stop.")
CFRunLoopRun()
```

- [ ] **Step 2: Run it and press each candidate key**

```bash
swift run spike-hotkey
```

Grant Accessibility to your terminal when prompted, then rerun. Press and hold each of: `fn`,
right `Cmd`, right `Option`, `F13`, `F5`. Record for each whether an event arrives at all,
whether press and release are distinguishable, and the keycode.

Right-hand modifiers are distinguished from left by keycode: right Cmd is 54 (left is 55),
right Option is 61 (left is 58). Confirm this on your keyboard rather than trusting it.

**Superseded in part by spike 002, 15 September 2026.** An earlier version of this paragraph
said left and right were distinguished "by keycode, not by flags". That is wrong. The flags
carry it too, in Apple's device-dependent modifier bits: left Ctrl `0x1`, right Ctrl `0x2000`,
left Shift `0x2`, right Shift `0x4`, left Cmd `0x8`, right Cmd `0x10`, left Opt `0x20`,
right Opt `0x40`. Observed directly: left Shift reports flags `131330`, which is
`0x20000` (maskShift) + `0x100` (baseline) + `0x2` (`NX_DEVICELSHIFTKEYMASK`). Either channel
identifies the side, and a binder can use both. See `docs/spikes/002-hotkey.md`.

- [ ] **Step 3: Test whether fn can be swallowed**

Change `options: .listenOnly` to `options: .defaultTap`, and in the callback return `nil`
when `flags.contains(.maskSecondaryFn)`. Rerun and check whether holding fn still triggers
the macOS fn behaviour (emoji picker, dictation, or whatever it is bound to in
System Settings > Keyboard).

If fn cannot be swallowed, Murmur must either instruct that fn be set to "Do Nothing" in
System Settings, or default to a different key. Record which.

- [ ] **Step 4: Write the findings**

`docs/spikes/002-hotkey.md`:

```markdown
# Spike 002: hotkey interception

Date: <date>. macOS 27.0, M4. Keyboard: <built-in / external model>.

## Per-key results
| Key | Event arrives | Press/release distinct | Keycode | Swallowable | Notes |
|---|---|---|---|---|---|
| fn | | | | | |
| right Cmd | | | | | |
| right Option | | | | | |
| F13 | | | | | |
| F5 | | | | | |

## Decision
Default key: <key>. Reason: <reason>.
Fallbacks offered in Settings: <list>.
Does fn require the user to set it to "Do Nothing"? <yes/no>

## Gotchas found
- <e.g. tap disabled by timeout, needs re-enable on .tapDisabledByTimeout>
```

- [ ] **Step 5: Commit the findings only**

```bash
git add docs/spikes/002-hotkey.md
git commit -m "docs: spike 002 findings, hotkey interception"
```

---

## Task 4: Spike — text injection across real apps

**THROWAWAY.** Ends by deleting all three spikes.

**Files:**
- Create: `Spikes/inject/main.swift` (deleted in this task)
- Create: `docs/spikes/003-injection.md` (kept)
- Modify: `Package.swift` (remove all three spike targets)

**Interfaces:**
- Consumes: nothing.
- Produces: `docs/spikes/003-injection.md`, listing which apps accept Unicode synthesis and which need the pasteboard fallback. Task 8 reads it.

- [ ] **Step 1: Write the spike**

Add temporarily to `Package.swift`:

```swift
        .executable(name: "spike-inject", targets: ["SpikeInject"]),
```
```swift
        .executableTarget(name: "SpikeInject", path: "Spikes/inject"),
```

`Spikes/inject/main.swift`:

```swift
import Cocoa

let text = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Move Thursday to 3 and send Sam the deck. Émoji: café 🎉"

print("Focus a text field in the target app. Injecting in 5 seconds…")
Thread.sleep(forTimeInterval: 5)

if IsSecureEventInputEnabled() {
    print("SECURE INPUT IS ON. Some app has enabled it; injection would be dropped.")
}

let source = CGEventSource(stateID: .combinedSessionState)

// Chunked, because CGEventKeyboardSetUnicodeString has a practical per-event limit.
for chunk in Array(text.utf16).chunked(into: 20) {
    guard
        let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
        let up   = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
    else { continue }
    var buffer = Array(chunk)
    down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: &buffer)
    up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: &buffer)
    down.post(tap: .cgSessionEventTap)
    up.post(tap: .cgSessionEventTap)
    usleep(1500)
}
print("Done.")

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
```

- [ ] **Step 2: Test it in five real apps**

```bash
swift run spike-inject
```

Run once per app, focusing a text field in each within the 5 second window. Test all five:
**Chrome** (an ordinary web textarea), **Slack** (message composer), **Terminal**,
**Xcode** (source editor), **Notes**.

For each, record: did the text arrive, was it complete, was the ordering correct, did the
accented characters and the emoji survive, and how fast did it feel.

- [ ] **Step 3: Test the refusal cases**

Focus a password field (the login field at `https://github.com/login`) and run it. The text
must not arrive. Confirm `IsSecureEventInputEnabled()` reports true while that field is
focused.

- [ ] **Step 4: Write the findings**

`docs/spikes/003-injection.md`:

```markdown
# Spike 003: text injection

Date: <date>. macOS 27.0, M4.

## Per-app results
| App | Text arrived | Complete | Order correct | Accents/emoji | Feel |
|---|---|---|---|---|---|
| Chrome | | | | | |
| Slack | | | | | |
| Terminal | | | | | |
| Xcode | | | | | |
| Notes | | | | | |

## Secure input
- Reported true while a password field was focused: <yes/no>
- Text was dropped as expected: <yes/no>

## Decisions this forces
- Chunk size that worked: <n> UTF-16 units
- Inter-chunk delay that worked: <n> microseconds
- Apps needing the pasteboard fallback: <list, or none>
```

- [ ] **Step 5: Verify the whole suite still passes**

Run: `swift test`
Expected: PASS.

- [ ] **Step 6: Delete all spike code**

```bash
rm -rf Spikes
```

Remove all three `.executable` product entries and all three `.executableTarget` entries from
`Package.swift`, leaving the library and test targets exactly as Task 1 defined them.

Run: `swift build`
Expected: builds clean with no spike targets.

- [ ] **Step 7: Commit**

```bash
git add -A
git commit -m "docs: spike 003 findings, text injection; remove spike code"
```

---

## Task 5: MurmurCore value types

**Files:**
- Create: `Sources/MurmurCore/AudioSamples.swift`
- Create: `Sources/MurmurCore/DictationTake.swift`
- Test: `Tests/MurmurCoreTests/DictationTakeTests.swift`

**Interfaces:**
- Consumes: `MurmurError` from Task 1.
- Produces: `struct AudioSamples` (`values: [Float]`, `sampleRate: Int`, `duration: TimeInterval`) and `struct DictationTake` (`id: UUID`, `startedAt: Date`, `text: String`, `appName: String`, `appBundleID: String`, `confidence: Float`, `wasInserted: Bool`). Used by Tasks 6, 7, 10 and 12.

- [ ] **Step 1: Write the failing test**

```swift
import Foundation
import Testing
@testable import MurmurCore

@Test func audioSamplesComputesDurationFromSampleRate() {
    let samples = AudioSamples(values: Array(repeating: 0, count: 32_000), sampleRate: 16_000)
    #expect(samples.duration == 2.0)
}

@Test func emptyAudioSamplesHaveZeroDuration() {
    #expect(AudioSamples(values: [], sampleRate: 16_000).duration == 0)
}

// The two below exercise the `sampleRate > 0` guard itself. Without them the guard is
// untested: the empty-samples case above returns 0 whether or not the guard exists,
// so deleting the guard would leave every test passing while NaN and Inf reach
// Tasks 6, 7, 10 and 12.

@Test func aZeroSampleRateYieldsZeroDurationRatherThanNaN() {
    let samples = AudioSamples(values: [1, 2, 3], sampleRate: 0)
    #expect(samples.duration == 0)
    #expect(!samples.duration.isNaN)
}

@Test func aNegativeSampleRateYieldsZeroDurationRatherThanANegativeOne() {
    let samples = AudioSamples(values: [1, 2, 3], sampleRate: -16_000)
    #expect(samples.duration == 0)
    #expect(samples.duration >= 0)
}

@Test func dictationTakeDefaultsToNotInserted() {
    let take = DictationTake(
        startedAt: Date(timeIntervalSince1970: 0),
        text: "On my way.",
        appName: "Messages",
        appBundleID: "com.apple.MobileSMS",
        confidence: 0.94
    )
    #expect(take.wasInserted == false)
    #expect(take.text == "On my way.")
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter MurmurCoreTests`
Expected: FAIL, `cannot find 'AudioSamples' in scope`.

- [ ] **Step 3: Write the minimal implementation**

`Sources/MurmurCore/AudioSamples.swift`:

```swift
import Foundation

public struct AudioSamples: Sendable, Equatable {
    public let values: [Float]
    public let sampleRate: Int

    public init(values: [Float], sampleRate: Int) {
        self.values = values
        self.sampleRate = sampleRate
    }

    public var duration: TimeInterval {
        guard sampleRate > 0 else { return 0 }
        return TimeInterval(values.count) / TimeInterval(sampleRate)
    }

    public var isEmpty: Bool { values.isEmpty }
}
```

`Sources/MurmurCore/DictationTake.swift`:

```swift
import Foundation

public struct DictationTake: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let startedAt: Date
    public let text: String
    public let appName: String
    public let appBundleID: String
    public let confidence: Float
    public var wasInserted: Bool

    public init(
        id: UUID = UUID(),
        startedAt: Date,
        text: String,
        appName: String,
        appBundleID: String,
        confidence: Float,
        wasInserted: Bool = false
    ) {
        self.id = id
        self.startedAt = startedAt
        self.text = text
        self.appName = appName
        self.appBundleID = appBundleID
        self.confidence = confidence
        self.wasInserted = wasInserted
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter MurmurCoreTests`
Expected: PASS, 6 tests.

- [ ] **Step 5: Commit**

```bash
git add Sources/MurmurCore Tests/MurmurCoreTests
git commit -m "feat: add AudioSamples and DictationTake value types"
```

---

## Task 6: SpeechCore transcriber

**Files:**
- Create: `Sources/SpeechCore/Transcriber.swift`
- Create: `Sources/SpeechCore/FakeTranscriber.swift`
- Create: `Sources/SpeechCore/ParakeetTranscriber.swift`
- Test: `Tests/SpeechCoreTests/TranscriberTests.swift`

**Read first:** `docs/spikes/001-fluidaudio.md`. If it recorded an API difference from the
Global Constraints block, the spike is correct and this task adapts.

**Interfaces:**
- Consumes: `AudioSamples`, `MurmurError` from Task 5.
- Produces: `protocol Transcriber { func transcribe(_ samples: AudioSamples) async throws -> Transcription }`, `struct Transcription { text: String, confidence: Float }`, `actor ParakeetTranscriber: Transcriber` with `init(version: ParakeetVersion = .englishOnly)` and `func prewarm() async throws`, and `struct FakeTranscriber: Transcriber`. Used by Task 12.

- [ ] **Step 1: Write the failing test**

```swift
import Foundation
import Testing
import MurmurCore
@testable import SpeechCore

@Test func fakeTranscriberReturnsItsConfiguredText() async throws {
    let subject = FakeTranscriber(text: "Ship it on Friday.", confidence: 0.91)
    let result = try await subject.transcribe(
        AudioSamples(values: Array(repeating: 0, count: 16_000), sampleRate: 16_000)
    )
    #expect(result.text == "Ship it on Friday.")
    #expect(result.confidence == 0.91)
}

@Test func transcribingEmptyAudioThrowsRatherThanReturningEmptyText() async throws {
    let subject = FakeTranscriber(text: "unused", confidence: 1.0)
    await #expect(throws: MurmurError.self) {
        _ = try await subject.transcribe(AudioSamples(values: [], sampleRate: 16_000))
    }
}

@Test func fakeTranscriberCanBeToldToFail() async throws {
    let subject = FakeTranscriber(failure: .transcriptionFailed(reason: "models missing"))
    await #expect(throws: MurmurError.transcriptionFailed(reason: "models missing")) {
        _ = try await subject.transcribe(
            AudioSamples(values: Array(repeating: 0, count: 16_000), sampleRate: 16_000)
        )
    }
}

// Pins the order of the two guards inside `transcribe`. Without this, the empty check
// and the failure injection could be swapped and every other test would still pass.
@Test func emptyAudioIsReportedEvenWhenAFailureIsInjected() async throws {
    let subject = FakeTranscriber(failure: .transcriptionFailed(reason: "models missing"))
    await #expect(throws: MurmurError.transcriptionFailed(reason: "no audio captured")) {
        _ = try await subject.transcribe(AudioSamples(values: [], sampleRate: 16_000))
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter SpeechCoreTests`
Expected: FAIL, `cannot find 'FakeTranscriber' in scope`.

- [ ] **Step 3: Write the protocol and the fake**

`Sources/SpeechCore/Transcriber.swift`:

```swift
import Foundation
import MurmurCore

public struct Transcription: Sendable, Equatable {
    public let text: String
    public let confidence: Float

    public init(text: String, confidence: Float) {
        self.text = text
        self.confidence = confidence
    }
}

public protocol Transcriber: Sendable {
    func transcribe(_ samples: AudioSamples) async throws -> Transcription
}
```

`Sources/SpeechCore/FakeTranscriber.swift`:

```swift
import Foundation
import MurmurCore

public struct FakeTranscriber: Transcriber {
    private let text: String
    private let confidence: Float
    private let failure: MurmurError?

    public init(text: String = "", confidence: Float = 1.0) {
        self.text = text
        self.confidence = confidence
        self.failure = nil
    }

    public init(failure: MurmurError) {
        self.text = ""
        self.confidence = 0
        self.failure = failure
    }

    public func transcribe(_ samples: AudioSamples) async throws -> Transcription {
        guard !samples.isEmpty else {
            throw MurmurError.transcriptionFailed(reason: "no audio captured")
        }
        if let failure { throw failure }
        return Transcription(text: text, confidence: confidence)
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter SpeechCoreTests`
Expected: PASS, 4 tests.

- [ ] **Step 5: Write the real transcriber**

`Sources/SpeechCore/ParakeetTranscriber.swift`. The actor holds the manager alive across takes
so the model load cost is paid once. The decoder state is reset per take because dictation
takes are independent utterances, not a continuous stream.

```swift
import Foundation
import FluidAudio
import MurmurCore

public enum ParakeetVersion: Sendable {
    case englishOnly      // AsrModelVersion.v2, better English recall
    case multilingual     // AsrModelVersion.v3, 25 European languages

    var fluid: AsrModelVersion {
        switch self {
        case .englishOnly:  return .v2
        case .multilingual: return .v3
        }
    }
}

public actor ParakeetTranscriber: Transcriber {
    private let version: ParakeetVersion

    /// The in-flight or completed model load, memoised.
    ///
    /// Storing the `Task` rather than the `AsrManager` is what makes this safe.
    /// Swift actors are reentrant: they suspend at every `await` and let other calls
    /// in. A `var manager: AsrManager?` checked for nil before an `await` is therefore
    /// racy — concurrent callers all see nil and all start a load. Measured: eight
    /// concurrent calls produced eight loads of a 451 MB model. `prewarm()` at launch
    /// racing an early dictation take hits this exactly.
    ///
    /// Assigning `loadTask` happens with no `await` between the nil check and the
    /// store, so a second caller always finds the first caller's task and awaits it.
    private var loadTask: Task<AsrManager, Error>?

    public init(version: ParakeetVersion = .englishOnly) {
        self.version = version
    }

    /// Downloads and loads models. Call once at launch so the first take is not slow.
    public func prewarm() async throws {
        _ = try await loadedManager()
    }

    private func loadedManager() async throws -> AsrManager {
        if let existing = loadTask {
            do {
                return try await existing.value
            } catch {
                discard(existing)
                throw error
            }
        }

        let version = self.version
        let task = Task<AsrManager, Error> {
            do {
                let models = try await AsrModels.downloadAndLoad(version: version.fluid)
                let created = AsrManager(config: .default)
                try await created.loadModels(models)
                return created
            } catch {
                throw MurmurError.transcriptionFailed(
                    reason: "could not load speech models: \(error.localizedDescription)"
                )
            }
        }
        loadTask = task

        do {
            return try await task.value
        } catch {
            discard(task)
            throw error
        }
    }

    /// Forgets a failed load so the next caller can retry, but only if no one has
    /// since stored a newer attempt.
    ///
    /// The identity check is not decoration. Several callers can be awaiting the same
    /// failing task. They resume independently, and the actor can admit a fresh caller
    /// between those resumptions. Clearing unconditionally would let a late resumer
    /// wipe that newer caller's in-flight load, causing a redundant one. `Task`
    /// conforms to `Equatable`, so comparing identity is enough.
    private func discard(_ failed: Task<AsrManager, Error>) {
        if loadTask == failed { loadTask = nil }
    }

    public func transcribe(_ samples: AudioSamples) async throws -> Transcription {
        guard !samples.isEmpty else {
            throw MurmurError.transcriptionFailed(reason: "no audio captured")
        }
        let manager = try await loadedManager()
        do {
            var state = try TdtDecoderState()
            let result = try await manager.transcribe(samples.values, decoderState: &state)
            return Transcription(
                text: result.text.trimmingCharacters(in: .whitespacesAndNewlines),
                confidence: result.confidence
            )
        } catch let error as MurmurError {
            throw error
        } catch {
            throw MurmurError.transcriptionFailed(reason: error.localizedDescription)
        }
    }
}
```

- [ ] **Step 6: Write an integration test against the real fixture**

`Tests/SpeechCoreTests/ParakeetIntegrationTests.swift`. Tagged so the fast suite can skip it,
because it needs downloaded models.

```swift
import Foundation
import Testing
import MurmurCore
import FluidAudio
@testable import SpeechCore

@Test(.disabled(if: ProcessInfo.processInfo.environment["MURMUR_SKIP_MODEL_TESTS"] != nil))
func parakeetTranscribesTheFixtureRecognisably() async throws {
    let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/hello.wav")

    let values = try AudioConverter().resampleAudioFile(fixture)
    let subject = ParakeetTranscriber(version: .englishOnly)
    let result = try await subject.transcribe(AudioSamples(values: values, sampleRate: 16_000))

    let lowered = result.text.lowercased()
    #expect(lowered.contains("launch"))
    #expect(lowered.contains("pricing page"))
    #expect(result.confidence > 0.5)
}
```

- [ ] **Step 7: Run it**

Run: `swift test --filter SpeechCoreTests`
Expected: PASS, 5 tests. The integration test is slow on first run.

Verify the skip switch works:
Run: `MURMUR_SKIP_MODEL_TESTS=1 swift test --filter SpeechCoreTests`
Expected: PASS, integration test reported as skipped.

- [ ] **Step 8: Commit**

```bash
git add Sources/SpeechCore Tests/SpeechCoreTests
git commit -m "feat: add Transcriber protocol with Parakeet and fake implementations"
```

---

## Task 7: Microphone capture and level metering

**Files:**
- Create: `Sources/AudioCapture/AudioLevelMeter.swift`
- Create: `Sources/AudioCapture/MicRecorder.swift`
- Test: `Tests/AudioCaptureTests/AudioLevelMeterTests.swift`

**Interfaces:**
- Consumes: `AudioSamples`, `MurmurError` from Task 5.
- Produces: `enum AudioLevelMeter { static func level(of: [Float]) -> Float }` returning 0...1, and `actor MicRecorder` with `func start(onLevel: @Sendable (Float) -> Void) async throws`, `func stop() async -> AudioSamples`. Used by Tasks 11 and 12.

- [ ] **Step 1: Write the failing test**

```swift
import Foundation   // sin() and log10() live here; without this the file will not compile
import Testing
@testable import AudioCapture

@Test func silenceMetersAtZero() {
    #expect(AudioLevelMeter.level(of: Array(repeating: 0, count: 512)) == 0)
}

@Test func fullScaleToneMetersNearOne() {
    let tone = (0..<512).map { i in sin(Float(i) * 0.3) }
    let level = AudioLevelMeter.level(of: tone)
    #expect(level > 0.6)
    #expect(level <= 1.0)
}

@Test func louderAudioMetersHigherThanQuieter() {
    let quiet = (0..<512).map { i in sin(Float(i) * 0.3) * 0.1 }
    let loud  = (0..<512).map { i in sin(Float(i) * 0.3) * 0.9 }
    #expect(AudioLevelMeter.level(of: loud) > AudioLevelMeter.level(of: quiet))
}

@Test func emptyBufferMetersAtZero() {
    #expect(AudioLevelMeter.level(of: []) == 0)
}

@Test func levelIsAlwaysClampedToUnitRange() {
    let clipping = Array(repeating: Float(12.0), count: 256)
    let level = AudioLevelMeter.level(of: clipping)
    #expect(level >= 0 && level <= 1)
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter AudioCaptureTests`
Expected: FAIL, `cannot find 'AudioLevelMeter' in scope`.

- [ ] **Step 3: Write the minimal implementation**

`Sources/AudioCapture/AudioLevelMeter.swift`:

```swift
import Foundation

/// Converts a buffer of PCM samples into a 0...1 level for the waveform.
/// Pure and synchronous so it can be unit tested without any audio hardware.
public enum AudioLevelMeter {
    /// Anything at or below this dBFS reads as silence.
    public static let floorDB: Float = -60

    public static func level(of samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sumOfSquares = samples.reduce(Float(0)) { $0 + $1 * $1 }
        let rms = (sumOfSquares / Float(samples.count)).squareRoot()
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        let normalized = (db - floorDB) / -floorDB
        return min(max(normalized, 0), 1)
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter AudioCaptureTests`
Expected: PASS, 5 tests.

- [ ] **Step 5: Write the recorder shell**

`Sources/AudioCapture/MicRecorder.swift`. Converts to 16 kHz mono via FluidAudio's converter,
because Parakeet requires exactly that and hand-rolled conversion is the documented cause of
empty transcripts.

**Buffers travel through an `AsyncStream`, and `stop()` drains it before reading.** An earlier
version of this task spawned one unstructured `Task` per tap callback. That is neither ordered
nor drainable, and it was measured losing 48 of 300 chunks and delivering the rest out of
sequence. Downstream that reads as a bad speech model rather than a queue bug.

```swift
import AVFoundation
import FluidAudio
import Foundation
import MurmurCore

public actor MicRecorder {
    /// The rate Parakeet requires. The converter below is built from this same
    /// constant so the two cannot drift apart.
    private static let targetSampleRate = 16_000

    /// One item from the audio tap. `conversionFailed` is carried through the stream
    /// rather than dropped silently, so the count survives to the caller.
    private enum Chunk: Sendable {
        case samples([Float])
        case conversionFailed
    }

    /// Three states, not a bool.
    ///
    /// `stop()` suspends while it drains, so a bare `isRunning` flag leaves a window in
    /// which `start()` sees "not running", clears `captured` out from under the drain
    /// still appending to it, and overwrites the live continuation. Hammering 400
    /// concurrent start/stop pairs corrupted 399 takes with a bool and 0 with this.
    /// `stopping` closes the window: a `start()` arriving mid-drain declines instead.
    private enum State: Sendable {
        case idle
        case running
        case stopping
    }

    private let engine = AVAudioEngine()
    private let converter = AudioConverter(sampleRate: Double(MicRecorder.targetSampleRate))
    private var captured: [Float] = []
    private var state: State = .idle
    private var continuation: AsyncStream<Chunk>.Continuation?
    private var drainTask: Task<Void, Never>?
    private var droppedBuffers = 0
    private var declinedStarts = 0

    public init() {}

    /// Buffers that failed conversion during the last take. Non-zero means audio was lost.
    public var droppedBufferCount: Int { droppedBuffers }

    /// `start()` calls that arrived while a previous take was still finalising.
    /// Expected to be zero in ordinary use; a non-zero value means takes are overlapping.
    public var declinedStartCount: Int { declinedStarts }

    public func start(onLevel: @escaping @Sendable (Float) -> Void) async throws {
        guard state == .idle else {
            // Do not fail silently. A dictation key that sometimes does nothing is the
            // worst failure this app can have, so a decline is reported through the same
            // error path as any other capture failure and surfaces in the pill.
            declinedStarts += 1
            throw MurmurError.captureFailed(reason: "still finishing the previous take")
        }
        state = .running
        captured.removeAll(keepingCapacity: true)
        droppedBuffers = 0

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            state = .idle
            throw MurmurError.captureFailed(reason: "no input device available")
        }

        // The AsyncStream is the ordering guarantee: `yield` is FIFO and one consumer
        // appends serially. Spawning an unstructured Task per buffer is neither ordered
        // nor drainable; measured over 300 chunks it kept 252, out of order, which reads
        // downstream as a bad speech model rather than a queue bug.
        let (stream, continuation) = AsyncStream<Chunk>.makeStream()
        self.continuation = continuation

        let converter = self.converter
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let resampled = try? converter.resampleBuffer(buffer) else {
                continuation.yield(.conversionFailed)
                return
            }
            onLevel(AudioLevelMeter.level(of: resampled))
            continuation.yield(.samples(resampled))
        }

        drainTask = Task { [weak self] in
            for await chunk in stream { await self?.accept(chunk) }
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            continuation.finish()
            await drainTask?.value
            drainTask = nil
            self.continuation = nil
            state = .idle
            throw MurmurError.captureFailed(reason: error.localizedDescription)
        }
    }

    private func accept(_ chunk: Chunk) {
        switch chunk {
        case .samples(let samples): captured.append(contentsOf: samples)
        case .conversionFailed:     droppedBuffers += 1
        }
    }

    public func stop() async -> AudioSamples {
        guard state == .running else {
            return AudioSamples(values: [], sampleRate: Self.targetSampleRate)
        }
        state = .stopping

        engine.inputNode.removeTap(onBus: 0)
        engine.stop()

        // Close the stream and wait for every yielded buffer to be appended before
        // reading `captured`. Without this the final buffers land after the read: the
        // end of an utterance is lost, or leaks into the front of the next take.
        continuation?.finish()
        await drainTask?.value
        drainTask = nil
        continuation = nil

        let samples = captured
        state = .idle
        return AudioSamples(values: samples, sampleRate: Self.targetSampleRate)
    }
}
```

- [ ] **Step 6: Run the whole suite**

Run: `swift test`
Expected: PASS. `MicRecorder` has no unit test; it is verified by hand in Task 12, Step 9.

- [ ] **Step 7: Commit**

```bash
git add Sources/AudioCapture Tests/AudioCaptureTests
git commit -m "feat: add audio level metering and microphone recorder"
```

---

## Task 8: Text injection with guards

**Files:**
- Create: `Sources/TextInjection/InjectionGuard.swift`
- Create: `Sources/TextInjection/TextInjector.swift`
- Create: `Sources/TextInjection/CGEventInjector.swift`
- Test: `Tests/TextInjectionTests/InjectionGuardTests.swift`

> **⚠️ `docs/spikes/003-injection.md` does not exist. Task 4 was descoped on 15 September 2026.**
>
> The injection spike was cut by Isaac's decision, and the reasoning holds: its failure modes are
> loud and diagnosable live, unlike the hotkey spike whose subject (`fn`) failed silently and
> invisibly. **The coverage is not lost.** Task 12's Step 9 manual acceptance already tests
> injection in Chrome, Slack, Terminal and Xcode, and already tests that a focused password
> field is refused. Those rows are now the first time this path is exercised.
>
> **Consequence for this task:** `chunkSize: 20` and `interChunkDelay: 1500` below are
> **unvalidated guesses**, not measured values. They are plausible and may well be right. Treat
> the first real run in Task 12 as the measurement, and expect to tune them there. If text
> arrives garbled, truncated, or out of order in any app, these two constants are the first
> place to look.
>
> Also unvalidated by cutting this task: whether accented characters and emoji survive Unicode
> synthesis, and whether the `IsSecureEventInputEnabled()` guard actually prevents typing rather
> than merely reporting a flag. The second of those is the one worth deliberately confirming in
> Task 12 rather than assuming.

**Interfaces:**
- Consumes: `MurmurError` from Task 5.
- Produces: `struct InjectionContext`, `enum InjectionRefusal { case secureInputEnabled, passwordField, appBlocked }` with `isSecurityContext` and `message`, `enum InjectionDecision { case allow, refuse(InjectionRefusal) }`, `enum InjectionGuard { static func decide(_:) -> InjectionDecision }`, `protocol TextInjector { func inject(_ text: String, into: InjectionContext) throws }`, `struct CGEventInjector: TextInjector`. Used by Task 12.

- [ ] **Step 1: Write the failing test**

```swift
import Testing
@testable import TextInjection

private func context(
    secureInput: Bool = false,
    focusedRole: String = "AXTextArea",
    bundleID: String = "com.apple.TextEdit",
    blocklist: Set<String> = []
) -> InjectionContext {
    InjectionContext(
        secureInputEnabled: secureInput,
        focusedElementRole: focusedRole,
        frontmostBundleID: bundleID,
        blockedBundleIDs: blocklist
    )
}

@Test func ordinaryTextFieldIsAllowed() {
    #expect(InjectionGuard.decide(context()) == .allow)
}

@Test func secureInputRefusesAndNamesTheCause() {
    let decision = InjectionGuard.decide(context(secureInput: true))
    #expect(decision == .refuse(.secureInputEnabled))
}

@Test func secureTextFieldRoleIsRefused() {
    let decision = InjectionGuard.decide(context(focusedRole: "AXSecureTextField"))
    #expect(decision == .refuse(.passwordField))
}

@Test func blockedAppIsRefused() {
    let decision = InjectionGuard.decide(
        context(bundleID: "com.agilebits.onepassword7", blocklist: ["com.agilebits.onepassword7"])
    )
    #expect(decision == .refuse(.appBlocked))
}

@Test func anAppNotOnTheBlocklistIsAllowed() {
    let decision = InjectionGuard.decide(
        context(bundleID: "com.apple.Safari", blocklist: ["com.agilebits.onepassword7"])
    )
    #expect(decision == .allow)
}

// Pins password-field over blocklist when secure input is false. Without this,
// swapping those two branches would leave every other test passing.
@Test func aPasswordFieldIsRefusedAsSuchEvenWhenTheAppIsAlsoBlocked() {
    let decision = InjectionGuard.decide(
        context(focusedRole: "AXSecureTextField", bundleID: "blocked.app",
                blocklist: ["blocked.app"])
    )
    #expect(decision == .refuse(.passwordField))
}

@Test func secureInputTakesPrecedenceOverEveryOtherReason() {
    let decision = InjectionGuard.decide(
        context(secureInput: true, focusedRole: "AXSecureTextField",
                bundleID: "blocked.app", blocklist: ["blocked.app"])
    )
    #expect(decision == .refuse(.secureInputEnabled))
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter TextInjectionTests`
Expected: FAIL, `cannot find 'InjectionContext' in scope`.

- [ ] **Step 3: Write the minimal implementation**

`Sources/TextInjection/InjectionGuard.swift`:

```swift
import Foundation

public struct InjectionContext: Sendable, Equatable {
    public let secureInputEnabled: Bool
    public let focusedElementRole: String
    public let frontmostBundleID: String
    public let blockedBundleIDs: Set<String>

    public init(
        secureInputEnabled: Bool,
        focusedElementRole: String,
        frontmostBundleID: String,
        blockedBundleIDs: Set<String>
    ) {
        self.secureInputEnabled = secureInputEnabled
        self.focusedElementRole = focusedElementRole
        self.frontmostBundleID = frontmostBundleID
        self.blockedBundleIDs = blockedBundleIDs
    }
}

/// Why an injection was refused.
///
/// Structured rather than a bare string because Task 12 must distinguish a refusal
/// made for a *security* reason from a benign one: the dictated words are written to
/// the vault for recovery, and words refused at a password prompt must never be.
/// Matching on prose to make that decision would be one typo away from writing a
/// password to disk.
public enum InjectionRefusal: Sendable, Equatable {
    case secureInputEnabled
    case passwordField
    case appBlocked

    /// True when the refusal means the text must not be persisted anywhere.
    public var isSecurityContext: Bool {
        switch self {
        case .secureInputEnabled, .passwordField: return true
        case .appBlocked:                          return false
        }
    }

    public var message: String {
        switch self {
        case .secureInputEnabled: return "secure input is enabled"
        case .passwordField:      return "the focused field is a password field"
        case .appBlocked:         return "dictation is switched off for this app"
        }
    }
}

public enum InjectionDecision: Sendable, Equatable {
    case allow
    case refuse(InjectionRefusal)
}

/// Decides whether text may be typed into the current context.
/// Pure: it reads a snapshot and returns a decision, so every rule is unit tested.
public enum InjectionGuard {
    public static func decide(_ context: InjectionContext) -> InjectionDecision {
        if context.secureInputEnabled {
            return .refuse(.secureInputEnabled)
        }
        if context.focusedElementRole == "AXSecureTextField" {
            return .refuse(.passwordField)
        }
        if context.blockedBundleIDs.contains(context.frontmostBundleID) {
            return .refuse(.appBlocked)
        }
        return .allow
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter TextInjectionTests`
Expected: PASS, 7 tests.

- [ ] **Step 5: Write the injector shell**

`Sources/TextInjection/TextInjector.swift`:

```swift
import Foundation

public protocol TextInjector: Sendable {
    func inject(_ text: String, into context: InjectionContext) throws
}
```

`Sources/TextInjection/CGEventInjector.swift`. Replace `chunkSize` and `interChunkDelay` with
the values recorded in `docs/spikes/003-injection.md`.

```swift
import ApplicationServices
import Carbon.HIToolbox   // IsSecureEventInputEnabled lives here, not in ApplicationServices
import Cocoa
import Foundation
import MurmurCore

public struct CGEventInjector: TextInjector {
    private let chunkSize: Int
    private let interChunkDelay: useconds_t

    public init(chunkSize: Int = 20, interChunkDelay: useconds_t = 1500) {
        self.chunkSize = chunkSize
        self.interChunkDelay = interChunkDelay
    }

    public func inject(_ text: String, into context: InjectionContext) throws {
        if case .refuse(let refusal) = InjectionGuard.decide(context) {
            throw MurmurError.injectionRefused(reason: refusal.message)
        }
        guard !text.isEmpty else { return }

        let source = CGEventSource(stateID: .combinedSessionState)
        let batches = chunked(text)
        for (index, batch) in batches.enumerated() {
            var buffer = batch
            guard
                let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                let up   = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            else {
                throw MurmurError.injectionRefused(reason: "could not create keyboard events")
            }
            down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: &buffer)
            up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: &buffer)
            down.post(tap: .cgSessionEventTap)
            up.post(tap: .cgSessionEventTap)
            if index < batches.count - 1 { usleep(interChunkDelay) }
        }
    }

    /// Splits into batches of at most `chunkSize` UTF-16 units, never splitting a
    /// grapheme cluster.
    ///
    /// Slicing raw UTF-16 at fixed offsets cuts emoji in half. A surrogate pair that
    /// straddles a boundary arrives as two unpaired surrogates in separate key events
    /// and the cursor receives replacement characters. Measured with `chunkSize` 20:
    /// "aaaaaaaaaaaaaaaaaaa\u{1F389} done" was delivered as
    /// "aaaaaaaaaaaaaaaaaaa\u{FFFD}\u{FFFD} done", corrupting at every alignment where the
    /// emoji crossed a multiple of 20. A grapheme longer than `chunkSize` is sent whole
    /// rather than split.
    private func chunked(_ text: String) -> [[UniChar]] {
        var batches: [[UniChar]] = []
        var current: [UniChar] = []
        for character in text {
            let units = Array(String(character).utf16)
            if !current.isEmpty && current.count + units.count > chunkSize {
                batches.append(current)
                current = []
            }
            current.append(contentsOf: units)
        }
        if !current.isEmpty { batches.append(current) }
        return batches
    }

    /// Reads the live context. Kept separate from `inject` so the guard stays testable.
    public static func currentContext(blockedBundleIDs: Set<String>) -> InjectionContext {
        let app = NSWorkspace.shared.frontmostApplication
        return InjectionContext(
            secureInputEnabled: IsSecureEventInputEnabled(),
            focusedElementRole: focusedRole(),
            frontmostBundleID: app?.bundleIdentifier ?? "",
            blockedBundleIDs: blockedBundleIDs
        )
    }

    private static func focusedRole() -> String {
        let system = AXUIElementCreateSystemWide()
        var focused: AnyObject?
        guard AXUIElementCopyAttributeValue(
            system, kAXFocusedUIElementAttribute as CFString, &focused
        ) == .success, let element = focused else { return "" }

        var role: AnyObject?
        guard AXUIElementCopyAttributeValue(
            element as! AXUIElement, kAXRoleAttribute as CFString, &role
        ) == .success else { return "" }

        return role as? String ?? ""
    }
}
```

- [ ] **Step 6: Run the whole suite**

Run: `swift test`
Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add Sources/TextInjection Tests/TextInjectionTests
git commit -m "feat: add text injection with secure-input and blocklist guards"
```

---

## Task 9: Hotkey engine

**Rewritten 15 September 2026 after spike 002.** The original version defaulted to `fn`, used a
closed five-case enum, and began capturing on key-down. Spike 002 established that `fn` produces
zero `CGEventTap` events on the target hardware, that F13 does not exist on it, and that left
Control is the chosen binding. Because left Control is a chord key, capturing on key-down would
start a dictation take on every `Ctrl-C`.

**Files:**
- Create: `Sources/HotkeyEngine/HotkeyKey.swift`
- Create: `Sources/HotkeyEngine/HotkeyStateMachine.swift`
- Create: `Sources/HotkeyEngine/EventTapHotkeySource.swift`
- Test: `Tests/HotkeyEngineTests/HotkeyKeyTests.swift`
- Test: `Tests/HotkeyEngineTests/HotkeyStateMachineTests.swift`
- Delete: `Tests/HotkeyEngineTests/Placeholder.swift`

**Read first:** `docs/spikes/002-hotkey.md`. Its "established / inferred / unknown" sections are
load-bearing here. In particular, left Control's flag value is a **prediction**, not a
measurement, and Step 9 below verifies it.

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `struct HotkeyKey` (captured keycode, kind, modifier mask, device mask, display name) with static presets and `HotkeyKey.default`; `enum HotkeyInput { case keyDown(at: Date), keyUp(at: Date), otherKeyDown(at: Date), thresholdElapsed(at: Date), escapePressed }`; `enum HotkeyAction { case none, armThreshold, beginHold, beginLatch, commit, cancel }`; `struct HotkeyStateMachine` with `init(holdThreshold: TimeInterval, doubleTapWindow: TimeInterval)` and `mutating func handle(_ input: HotkeyInput) -> HotkeyAction`; `final class EventTapHotkeySource`. Used by Task 12.

**Behaviour being specified.**

| Situation | Result |
|---|---|
| Key held past the threshold, then released | One take |
| Key pressed and released before the threshold | No take. The press arms double-tap. |
| Another key pressed before the threshold | No take. The chord passes through untouched. |
| Two quick presses inside the double-tap window | Latch the microphone open until the next press commits |
| Another key pressed while already capturing | Ignored. The chord window has passed; the user is typing. |
| Escape while capturing | Throw the take away |

**Why `armThreshold` exists.** The state machine stays pure: it never reads a clock and never
schedules anything. On key-down it returns `.armThreshold`, which tells the shell to schedule a
`.thresholdElapsed` input. That keeps every timing rule unit-testable with no waiting.

- [ ] **Step 1: Write the failing tests for HotkeyKey**

`Tests/HotkeyEngineTests/HotkeyKeyTests.swift`:

```swift
import Foundation   // JSONEncoder/JSONDecoder live here; without this the file will not compile
import Testing
@testable import HotkeyEngine

@Test func defaultKeyIsLeftControl() {
    let key = HotkeyKey.default
    #expect(key.keyCode == 59)
    #expect(key.kind == .modifier)
    #expect(key.modifierMask == 0x40000)
    #expect(key.deviceMask == 0x1)
    #expect(key.displayName == "left Control")
}

@Test func leftAndRightVariantsOfTheSameModifierDifferOnlyBySideInfo() {
    #expect(HotkeyKey.leftCommand.modifierMask == HotkeyKey.rightCommand.modifierMask)
    #expect(HotkeyKey.leftCommand.keyCode != HotkeyKey.rightCommand.keyCode)
    #expect(HotkeyKey.leftCommand.deviceMask != HotkeyKey.rightCommand.deviceMask)
}

@Test func aModifierKeyMatchesFlagsCarryingItsDeviceBit() {
    let observed: UInt64 = 0x40000 | 0x100 | 0x1     // left Control held, plus baseline
    #expect(HotkeyKey.leftControl.matches(flags: observed))
}

@Test func aModifierKeyDoesNotMatchTheOtherSidesDeviceBit() {
    let rightControlHeld: UInt64 = 0x40000 | 0x100 | 0x2000
    #expect(!HotkeyKey.leftControl.matches(flags: rightControlHeld))
}

@Test func aModifierKeyDoesNotMatchWhenItsClassBitIsAbsent() {
    let leftShiftHeld: UInt64 = 0x20000 | 0x100 | 0x2
    #expect(!HotkeyKey.leftControl.matches(flags: leftShiftHeld))
}

@Test func anArbitraryCapturedPlainKeyCanBeBound() {
    let captured = HotkeyKey(keyCode: 96, kind: .plain, modifierMask: 0,
                             deviceMask: 0, displayName: "F5")
    #expect(captured.kind == .plain)
    #expect(captured.keyCode == 96)
}

@Test func plainKeysNeverMatchOnFlags() {
    let captured = HotkeyKey(keyCode: 96, kind: .plain, modifierMask: 0,
                             deviceMask: 0, displayName: "F5")
    #expect(!captured.matches(flags: 0x40000 | 0x100 | 0x1))
}

@Test func hotkeyKeySurvivesACodableRoundTrip() throws {
    let encoded = try JSONEncoder().encode(HotkeyKey.default)
    let decoded = try JSONDecoder().decode(HotkeyKey.self, from: encoded)
    #expect(decoded == HotkeyKey.default)
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter HotkeyKeyTests`
Expected: FAIL, `cannot find 'HotkeyKey' in scope`.

- [ ] **Step 3: Write HotkeyKey**

`Sources/HotkeyEngine/HotkeyKey.swift`. The device masks are Apple's `NX_DEVICE*KEYMASK`
constants, recorded in `docs/spikes/002-hotkey.md`. Only the left-Shift value was observed
directly; the rest are documented constants.

```swift
import Foundation

/// A key captured from the keyboard and bound to dictation.
///
/// Stored as a value rather than an enum case so onboarding can bind whatever
/// the user presses. The named presets below are conveniences, not the whole set.
public struct HotkeyKey: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Equatable, Codable {
        /// Arrives as `.keyDown` / `.keyUp` with a keycode.
        case plain
        /// Arrives as `.flagsChanged`; identified by mask bits rather than key events.
        case modifier
    }

    public let keyCode: Int64
    public let kind: Kind
    /// The modifier class bit, e.g. `0x40000` for Control. Zero for plain keys.
    public let modifierMask: UInt64
    /// Apple's device-dependent bit identifying which side, e.g. `0x1` for left Control.
    /// Zero for plain keys.
    public let deviceMask: UInt64
    public let displayName: String

    public init(
        keyCode: Int64,
        kind: Kind,
        modifierMask: UInt64,
        deviceMask: UInt64,
        displayName: String
    ) {
        self.keyCode = keyCode
        self.kind = kind
        self.modifierMask = modifierMask
        self.deviceMask = deviceMask
        self.displayName = displayName
    }

    /// True when `flags` indicate this specific key is held.
    /// Both the class bit and the side bit must be present, so left and right
    /// variants of the same modifier never match each other.
    public func matches(flags: UInt64) -> Bool {
        guard kind == .modifier else { return false }
        return (flags & modifierMask) == modifierMask
            && (flags & deviceMask) == deviceMask
    }

    public static let leftControl  = HotkeyKey(keyCode: 59, kind: .modifier,
        modifierMask: 0x40000, deviceMask: 0x1,    displayName: "left Control")
    public static let rightControl = HotkeyKey(keyCode: 62, kind: .modifier,
        modifierMask: 0x40000, deviceMask: 0x2000, displayName: "right Control")
    public static let leftCommand  = HotkeyKey(keyCode: 55, kind: .modifier,
        modifierMask: 0x100000, deviceMask: 0x8,   displayName: "left Command")
    public static let rightCommand = HotkeyKey(keyCode: 54, kind: .modifier,
        modifierMask: 0x100000, deviceMask: 0x10,  displayName: "right Command")
    public static let leftOption   = HotkeyKey(keyCode: 58, kind: .modifier,
        modifierMask: 0x80000, deviceMask: 0x20,   displayName: "left Option")
    public static let rightOption  = HotkeyKey(keyCode: 61, kind: .modifier,
        modifierMask: 0x80000, deviceMask: 0x40,   displayName: "right Option")

    /// Spike 002: `fn` produces no events on this hardware and F13 does not exist on it.
    /// Left Control is the measured-viable default.
    public static let `default` = HotkeyKey.leftControl
}
```

Delete `Sources/HotkeyEngine/Placeholder.swift`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter HotkeyKeyTests`
Expected: PASS, 8 tests.

- [ ] **Step 5: Write the failing tests for the state machine**

`Tests/HotkeyEngineTests/HotkeyStateMachineTests.swift`. Delete
`Tests/HotkeyEngineTests/Placeholder.swift` if it still exists.

```swift
import Foundation
import Testing
@testable import HotkeyEngine

private let t0 = Date(timeIntervalSince1970: 1_000)
private func at(_ offset: TimeInterval) -> Date { t0.addingTimeInterval(offset) }

private func machine() -> HotkeyStateMachine {
    HotkeyStateMachine(holdThreshold: 0.25, doubleTapWindow: 0.3)
}

// MARK: - The threshold

@Test func keyDownArmsTheThresholdRatherThanCapturingImmediately() {
    var m = machine()
    #expect(m.handle(.keyDown(at: at(0))) == .armThreshold)
}

@Test func captureBeginsOnlyOnceTheThresholdElapses() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    #expect(m.handle(.thresholdElapsed(at: at(0.25))) == .beginHold)
}

@Test func releasingBeforeTheThresholdProducesNoTake() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    #expect(m.handle(.keyUp(at: at(0.1))) == .none)
}

@Test func releasingAfterTheThresholdCommits() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.thresholdElapsed(at: at(0.25)))
    #expect(m.handle(.keyUp(at: at(2.0))) == .commit)
}

// MARK: - Chords, the reason the threshold exists

@Test func anotherKeyBeforeTheThresholdAbandonsTheTake() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    #expect(m.handle(.otherKeyDown(at: at(0.05))) == .none)
}

@Test func aChordDoesNotCaptureEvenIfTheThresholdFiresLate() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.otherKeyDown(at: at(0.05)))
    #expect(m.handle(.thresholdElapsed(at: at(0.25))) == .none)
}

@Test func releasingAfterAChordCommitsNothing() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.otherKeyDown(at: at(0.05)))
    #expect(m.handle(.keyUp(at: at(0.2))) == .none)
}

@Test func anotherKeyWhileAlreadyCapturingIsIgnored() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.thresholdElapsed(at: at(0.25)))
    #expect(m.handle(.otherKeyDown(at: at(0.5))) == .none)
    #expect(m.handle(.keyUp(at: at(1.0))) == .commit)
}

// MARK: - Latching

@Test func twoQuickPressesLatch() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.keyUp(at: at(0.1)))
    #expect(m.handle(.keyDown(at: at(0.2))) == .beginLatch)
}

@Test func aSecondPressAfterTheWindowArmsTheThresholdAgain() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.keyUp(at: at(0.1)))
    #expect(m.handle(.keyDown(at: at(5.0))) == .armThreshold)
}

@Test func aChordDoesNotArmTheLatch() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.otherKeyDown(at: at(0.05)))
    _ = m.handle(.keyUp(at: at(0.1)))
    #expect(m.handle(.keyDown(at: at(0.2))) == .armThreshold)
}

@Test func releasingWhileLatchedKeepsTheMicrophoneOpen() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.keyUp(at: at(0.1)))
    _ = m.handle(.keyDown(at: at(0.2)))
    #expect(m.handle(.keyUp(at: at(0.3))) == .none)
}

@Test func pressingAgainWhileLatchedCommits() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.keyUp(at: at(0.1)))
    _ = m.handle(.keyDown(at: at(0.2)))
    _ = m.handle(.keyUp(at: at(0.3)))
    #expect(m.handle(.keyDown(at: at(4.0))) == .commit)
}

// MARK: - Cancelling

@Test func escapeWhileCapturingCancels() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.thresholdElapsed(at: at(0.25)))
    #expect(m.handle(.escapePressed) == .cancel)
}

@Test func escapeWhileLatchedCancels() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.keyUp(at: at(0.1)))
    _ = m.handle(.keyDown(at: at(0.2)))
    #expect(m.handle(.escapePressed) == .cancel)
}

@Test func escapeBeforeTheThresholdCancelsNothingButDisarms() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    #expect(m.handle(.escapePressed) == .none)
    #expect(m.handle(.thresholdElapsed(at: at(0.25))) == .none)
}

@Test func escapeWhenIdleDoesNothing() {
    var m = machine()
    #expect(m.handle(.escapePressed) == .none)
}

@Test func afterCancellingTheNextPressArmsAFreshThreshold() {
    var m = machine()
    _ = m.handle(.keyDown(at: at(0)))
    _ = m.handle(.thresholdElapsed(at: at(0.25)))
    _ = m.handle(.escapePressed)
    #expect(m.handle(.keyDown(at: at(1.0))) == .armThreshold)
}

// MARK: - Stray input

@Test func releasingWithoutPressingDoesNothing() {
    var m = machine()
    #expect(m.handle(.keyUp(at: at(0))) == .none)
}

@Test func aStrayThresholdWhenIdleDoesNothing() {
    var m = machine()
    #expect(m.handle(.thresholdElapsed(at: at(0.25))) == .none)
}

@Test func anotherKeyWhenIdleDoesNothing() {
    var m = machine()
    #expect(m.handle(.otherKeyDown(at: at(0))) == .none)
}
```

- [ ] **Step 6: Run the tests to verify they fail**

Run: `swift test --filter HotkeyStateMachineTests`
Expected: FAIL, `cannot find 'HotkeyStateMachine' in scope`.

- [ ] **Step 7: Write the state machine**

`Sources/HotkeyEngine/HotkeyStateMachine.swift`:

```swift
import Foundation

public enum HotkeyInput: Sendable, Equatable {
    case keyDown(at: Date)
    case keyUp(at: Date)
    /// Any key other than the bound one went down. Signals a chord.
    case otherKeyDown(at: Date)
    /// The shell's scheduled threshold fired. Only meaningful while a press is pending.
    case thresholdElapsed(at: Date)
    case escapePressed
}

public enum HotkeyAction: Sendable, Equatable {
    case none
    /// Schedule a `.thresholdElapsed` input after the hold threshold.
    case armThreshold
    case beginHold
    case beginLatch
    case commit
    case cancel
}

/// Turns raw key transitions into dictation intent.
///
/// Pure and deterministic: time arrives as a parameter, never read from a clock,
/// and nothing is scheduled here. The shell schedules `.thresholdElapsed` when
/// told to by `.armThreshold`.
///
/// The threshold exists because the default key is a modifier that is also used in
/// chords. Without it, every `Ctrl-C` would start a dictation take.
public struct HotkeyStateMachine: Sendable {
    private enum State: Sendable {
        case idle
        /// Key is down but the threshold has not fired yet. Could still turn out to be a chord.
        case pending
        /// Threshold passed with no other key. Capturing.
        case holding
        /// Microphone latched open by a double tap.
        case latched
        /// A chord was detected. Wait for the key to come back up, doing nothing.
        case abandoned
    }

    private var state: State = .idle
    private var lastReleaseAt: Date?
    private let holdThreshold: TimeInterval
    private let doubleTapWindow: TimeInterval

    public init(holdThreshold: TimeInterval = 0.25, doubleTapWindow: TimeInterval = 0.3) {
        self.holdThreshold = holdThreshold
        self.doubleTapWindow = doubleTapWindow
    }

    public mutating func handle(_ input: HotkeyInput) -> HotkeyAction {
        switch (state, input) {

        case (.idle, .keyDown(let now)):
            if let last = lastReleaseAt, now.timeIntervalSince(last) <= doubleTapWindow {
                state = .latched
                lastReleaseAt = nil
                return .beginLatch
            }
            state = .pending
            return .armThreshold

        case (.pending, .thresholdElapsed):
            state = .holding
            return .beginHold

        case (.pending, .otherKeyDown):
            state = .abandoned
            return .none

        case (.pending, .keyUp(let now)):
            state = .idle
            lastReleaseAt = now
            return .none

        case (.pending, .escapePressed):
            state = .abandoned
            return .none

        case (.abandoned, .keyUp):
            state = .idle
            lastReleaseAt = nil
            return .none

        case (.holding, .keyUp(let now)):
            state = .idle
            lastReleaseAt = now
            return .commit

        case (.holding, .escapePressed), (.latched, .escapePressed):
            state = .idle
            lastReleaseAt = nil
            return .cancel

        case (.latched, .keyDown):
            state = .idle
            lastReleaseAt = nil
            return .commit

        default:
            return .none
        }
    }
}
```

- [ ] **Step 8: Run the tests to verify they pass**

Run: `swift test --filter HotkeyStateMachineTests`
Expected: PASS, 21 tests.

- [ ] **Step 9: Verify spike 002's prediction about left Control**

`docs/spikes/002-hotkey.md` predicts, but never measured, that left Control held alone reports
flags `0x40101` (262401) at keycode 59. Confirm it before building the event tap on top of it.

Write a temporary scratch file at `/tmp/verify-ctrl.swift`, run it, hold left Control, and read
the printed flags:

```swift
import Cocoa

guard AXIsProcessTrustedWithOptions(
    ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
) else { print("Grant Accessibility, then rerun."); exit(1) }

let tap = CGEvent.tapCreate(
    tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
    eventsOfInterest: CGEventMask(1 << CGEventType.flagsChanged.rawValue),
    callback: { _, _, event, _ in
        let flags = event.flags.rawValue
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        print("keycode=\(code) flags=\(flags) (0x\(String(flags, radix: 16)))")
        return Unmanaged.passUnretained(event)
    }, userInfo: nil)!
CFRunLoopAddSource(CFRunLoopGetCurrent(),
                   CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0), .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)
print("Hold left Control. Expecting keycode=59 flags=262401. Ctrl-C to quit.")
CFRunLoopRun()
```

Run: `swift /tmp/verify-ctrl.swift`

If the observed value differs, **the observed value wins**: correct `HotkeyKey.leftControl` and
`docs/spikes/002-hotkey.md`, and say so in your report. A prediction that fails is information,
not a problem. Delete `/tmp/verify-ctrl.swift` afterwards.

Note the literal string `"AXTrustedCheckOptionPrompt"`. The documented constant
`kAXTrustedCheckOptionPrompt.takeUnretainedValue()` is a **hard compile error** under Swift 6
strict concurrency in this package. Spike 002 hit this; do not reintroduce it.

- [ ] **Step 10: Write the event tap shell**

`Sources/HotkeyEngine/EventTapHotkeySource.swift`. It observes, feeds the state machine, and
schedules the threshold. It makes no decisions of its own.

```swift
import ApplicationServices
import Cocoa
import Foundation

/// Watches the keyboard and drives a HotkeyStateMachine.
/// All decisions live in the state machine; this type only observes and schedules.
public final class EventTapHotkeySource: @unchecked Sendable {
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var machine: HotkeyStateMachine
    private let key: HotkeyKey
    private let holdThreshold: TimeInterval
    private let onAction: @Sendable (HotkeyAction) -> Void
    private var wasKeyDown = false
    private var thresholdWorkItem: DispatchWorkItem?

    private static let escapeKeyCode: Int64 = 53

    public init(
        key: HotkeyKey = .default,
        holdThreshold: TimeInterval = 0.25,
        doubleTapWindow: TimeInterval = 0.3,
        onAction: @escaping @Sendable (HotkeyAction) -> Void
    ) {
        self.key = key
        self.holdThreshold = holdThreshold
        self.machine = HotkeyStateMachine(
            holdThreshold: holdThreshold, doubleTapWindow: doubleTapWindow
        )
        self.onAction = onAction
    }

    public static var hasAccessibilityPermission: Bool { AXIsProcessTrusted() }

    /// Prompts for Accessibility. The literal key string is deliberate: the documented
    /// constant `kAXTrustedCheckOptionPrompt` fails to compile under Swift 6 strict concurrency.
    @discardableResult
    public static func requestAccessibilityPermission() -> Bool {
        AXIsProcessTrustedWithOptions(
            ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
        )
    }

    public func start() throws {
        // `.keyUp` is needed for a plain-key binding: a modifier's release arrives as
        // `.flagsChanged`, but F5's does not. Without it, a plain key could begin a take
        // and never end one, so hold-and-commit would never fire for anything the
        // onboarding binder captured that is not a modifier.
        let mask = (1 << CGEventType.flagsChanged.rawValue)
                 | (1 << CGEventType.keyDown.rawValue)
                 | (1 << CGEventType.keyUp.rawValue)

        let created = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                Unmanaged<EventTapHotkeySource>.fromOpaque(refcon)
                    .takeUnretainedValue()
                    .handle(type: type, event: event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )

        guard let created else {
            throw NSError(domain: "Murmur.Hotkey", code: 1, userInfo: [
                NSLocalizedDescriptionKey:
                    "Could not create the keyboard tap. Accessibility permission is required."
            ])
        }

        tap = created
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
    }

    public func stop() {
        thresholdWorkItem?.cancel()
        thresholdWorkItem = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
    }

    private func handle(type: CGEventType, event: CGEvent) {
        // The system disables the tap if a callback runs long. Re-enable and carry on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }

        let now = Date()
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

        if type == .keyDown {
            if keyCode == Self.escapeKeyCode {
                emit(machine.handle(.escapePressed))
                return
            }
            // Any other key going down is a potential chord partner.
            if !(key.kind == .plain && keyCode == key.keyCode) {
                emit(machine.handle(.otherKeyDown(at: now)))
                return
            }
            emit(machine.handle(.keyDown(at: now)))
            return
        }

        if type == .keyUp {
            // Only the bound plain key's release is interesting. A modifier's release
            // arrives as `.flagsChanged` and is handled below; every other key's release
            // is noise.
            if key.kind == .plain, keyCode == key.keyCode {
                emit(machine.handle(.keyUp(at: now)))
            }
            return
        }

        guard key.kind == .modifier, type == .flagsChanged else { return }

        let isDown = key.matches(flags: event.flags.rawValue)
        guard isDown != wasKeyDown else { return }
        wasKeyDown = isDown
        emit(machine.handle(isDown ? .keyDown(at: now) : .keyUp(at: now)))
    }

    private func emit(_ action: HotkeyAction) {
        switch action {
        case .none:
            return
        case .armThreshold:
            scheduleThreshold()
        case .beginHold, .beginLatch, .commit, .cancel:
            thresholdWorkItem?.cancel()
            thresholdWorkItem = nil
            onAction(action)
        }
    }

    private func scheduleThreshold() {
        thresholdWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.emit(self.machine.handle(.thresholdElapsed(at: Date())))
        }
        thresholdWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + holdThreshold, execute: item)
    }
}
```

- [ ] **Step 11: Run the whole suite**

Run: `swift test`
Expected: PASS, with zero warnings in the output.

- [ ] **Step 12: Commit**

```bash
git add Sources/HotkeyEngine Tests/HotkeyEngineTests
git commit -m "feat: add hotkey engine with hold threshold and chord abandonment"
```


## Task 10: Vault dictation log

**Files:**
- Create: `Sources/Vault/VaultLocator.swift`
- Create: `Sources/Vault/DictationLogFormatter.swift`
- Create: `Sources/Vault/VaultWriter.swift`
- Test: `Tests/VaultTests/DictationLogTests.swift`

**Interfaces:**
- Consumes: `DictationTake`, `MurmurError` from Task 5.
- Produces: `enum VaultLocator { static func dictationLogPath(for: Date) -> String }`, `enum DictationLogFormatter { static func header(for:) -> String, static func entry(for:) -> String }`, `struct VaultWriter` with `init(root: URL)` and `func append(_ take: DictationTake) throws`. Used by Task 12.

- [ ] **Step 1: Write the failing test**

```swift
import Foundation
import Testing
import MurmurCore
@testable import Vault

private var referenceDate: Date {
    var components = DateComponents()
    components.year = 2026; components.month = 9; components.day = 15
    components.hour = 15; components.minute = 42
    // Built in the machine's own zone, not a fixed one. The formatters under test use the
    // system zone, which is correct product behaviour: a dictation log should be stamped in
    // the writer's local time. Pinning a zone here instead made the test pass only in that
    // zone — it failed on a machine in America/Chicago.
    components.timeZone = .current
    return Calendar(identifier: .gregorian).date(from: components)!
}

private func take(text: String = "On my way.", app: String = "Messages") -> DictationTake {
    DictationTake(
        startedAt: referenceDate,
        text: text,
        appName: app,
        appBundleID: "com.apple.MobileSMS",
        confidence: 0.94,
        wasInserted: true
    )
}

@Test func logPathIsGroupedByDate() {
    #expect(VaultLocator.dictationLogPath(for: referenceDate) == "dictation/2026-09-15.md")
}

@Test func headerCarriesFrontmatterForTheDay() {
    let header = DictationLogFormatter.header(for: referenceDate)
    #expect(header.hasPrefix("---\n"))
    #expect(header.contains("type: dictation"))
    #expect(header.contains("date: 2026-09-15"))
}

@Test func entryRecordsTimeAppAndText() {
    let entry = DictationLogFormatter.entry(for: take())
    #expect(entry.contains("## 15:42 · Messages"))
    #expect(entry.contains("On my way."))
}

@Test func uninsertedTakeIsMarkedSoItCanBeRecovered() {
    var uninserted = take()
    uninserted.wasInserted = false
    let entry = DictationLogFormatter.entry(for: uninserted)
    #expect(entry.contains("not inserted"))
}

@Test func writerCreatesTheFileWithAHeaderOnFirstAppend() throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }

    let writer = VaultWriter(root: root)
    try writer.append(take())

    let file = root.appendingPathComponent("dictation/2026-09-15.md")
    let contents = try String(contentsOf: file, encoding: .utf8)
    #expect(contents.contains("type: dictation"))
    #expect(contents.contains("On my way."))
}

@Test func secondAppendOnTheSameDayDoesNotRepeatTheHeader() throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }

    let writer = VaultWriter(root: root)
    try writer.append(take(text: "On my way."))
    try writer.append(take(text: "Ship it on Friday."))

    let file = root.appendingPathComponent("dictation/2026-09-15.md")
    let contents = try String(contentsOf: file, encoding: .utf8)
    let headerCount = contents.components(separatedBy: "type: dictation").count - 1
    #expect(headerCount == 1)
    #expect(contents.contains("On my way."))
    #expect(contents.contains("Ship it on Friday."))
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter VaultTests`
Expected: FAIL, `cannot find 'VaultLocator' in scope`.

- [ ] **Step 3: Write the minimal implementation**

`Sources/Vault/VaultLocator.swift`:

```swift
import Foundation

public enum VaultLocator {
    static func dayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    public static func dictationLogPath(for date: Date) -> String {
        "dictation/\(dayFormatter().string(from: date)).md"
    }
}
```

`Sources/Vault/DictationLogFormatter.swift`:

```swift
import Foundation
import MurmurCore

public enum DictationLogFormatter {
    public static func header(for date: Date) -> String {
        """
        ---
        type: dictation
        date: \(VaultLocator.dayFormatter().string(from: date))
        ---

        """
    }

    public static func entry(for take: DictationTake) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "HH:mm"
        let time = formatter.string(from: take.startedAt)
        let suffix = take.wasInserted ? "" : " (not inserted)"
        return """
        ## \(time) · \(take.appName)\(suffix)
        \(take.text)


        """
    }
}
```

`Sources/Vault/VaultWriter.swift`:

```swift
import Foundation
import MurmurCore

/// Writes dictation takes into the vault.
///
/// An actor, not a struct. `append` checks whether the file exists and then writes,
/// and those two steps must not interleave: two concurrent appends can both see "no
/// file", both take the create path, and the second `.atomic` write then replaces the
/// first entry and its header outright. That is silent data loss, not an error.
/// Today's only caller is main-actor serialised, but the meeting notes in a later plan
/// write into this same vault, so the serialisation belongs here rather than in a
/// convention callers have to remember.
public actor VaultWriter {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public func append(_ take: DictationTake) throws {
        let relative = VaultLocator.dictationLogPath(for: take.startedAt)
        let file = root.appendingPathComponent(relative)
        let directory = file.deletingLastPathComponent()

        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true
            )
        } catch {
            throw MurmurError.vaultUnavailable(reason: error.localizedDescription)
        }

        let isNew = !FileManager.default.fileExists(atPath: file.path)
        let text = (isNew ? DictationLogFormatter.header(for: take.startedAt) : "")
            + DictationLogFormatter.entry(for: take)

        guard let data = text.data(using: .utf8) else {
            throw MurmurError.vaultUnavailable(reason: "could not encode the entry")
        }

        do {
            if isNew {
                try data.write(to: file, options: .atomic)
            } else {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            }
        } catch {
            throw MurmurError.vaultUnavailable(reason: error.localizedDescription)
        }
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter VaultTests`
Expected: PASS, 6 tests.

- [ ] **Step 5: Commit**

```bash
git add Sources/Vault Tests/VaultTests
git commit -m "feat: add Markdown dictation log writer"
```

---

## Task 11: Pill UI

**Files:**
- Create: `Sources/MurmurUI/WaveformBuffer.swift`
- Create: `Sources/MurmurUI/PillState.swift`
- Create: `Sources/MurmurUI/WaveformView.swift`
- Create: `Sources/MurmurUI/PillView.swift`
- Create: `Sources/MurmurUI/PillPanel.swift`
- Test: `Tests/MurmurUITests/WaveformBufferTests.swift`
- Test: `Tests/MurmurUITests/PillStateTests.swift`

**Design reference:** `docs/design/reference/pill-states-a.png`, `pill-states-b.png`,
`pill-transition.png`, and spec section 4.1. The waveform is a **scrolling amplitude history**:
new samples enter at the right and push older ones left.

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `struct WaveformBuffer` with `init(barCount: Int)`, `mutating func push(_ level: Float)`, `var bars: [Float]`; `enum PillState { case hidden, listening, latched, transcribing, settled(text: String), error(message: String) }`; `final class PillPanel` with `func show(_ state: PillState)`, `func updateLevel(_ level: Float)`, `func hide()`. Used by Task 12.

- [ ] **Step 1: Write the failing tests**

`Tests/MurmurUITests/WaveformBufferTests.swift`:

```swift
import Testing
@testable import MurmurUI

@Test func newBufferIsAllSilence() {
    let buffer = WaveformBuffer(barCount: 8)
    #expect(buffer.bars.count == 8)
    #expect(buffer.bars.allSatisfy { $0 == 0 })
}

@Test func pushedLevelLandsAtTheEnd() {
    var buffer = WaveformBuffer(barCount: 8)
    buffer.push(0.7)
    #expect(buffer.bars.last == 0.7)
    #expect(buffer.bars.first == 0)
}

@Test func historyScrollsOldestOut() {
    var buffer = WaveformBuffer(barCount: 3)
    buffer.push(0.1); buffer.push(0.2); buffer.push(0.3)
    #expect(buffer.bars == [0.1, 0.2, 0.3])
    buffer.push(0.4)
    #expect(buffer.bars == [0.2, 0.3, 0.4])
}

@Test func levelsAreClampedToUnitRange() {
    var buffer = WaveformBuffer(barCount: 2)
    buffer.push(4.2)
    buffer.push(-1.0)
    #expect(buffer.bars == [1.0, 0.0])
}

@Test func resetReturnsToSilence() {
    var buffer = WaveformBuffer(barCount: 4)
    buffer.push(0.9)
    buffer.reset()
    #expect(buffer.bars.allSatisfy { $0 == 0 })
}
```

`Tests/MurmurUITests/PillStateTests.swift`:

```swift
import Testing
@testable import MurmurUI

@Test func onlyCapturingStatesShowAWaveform() {
    #expect(PillState.listening.showsWaveform)
    #expect(PillState.latched.showsWaveform)
    #expect(!PillState.settled(text: "On my way.").showsWaveform)
    #expect(!PillState.hidden.showsWaveform)
}

@Test func onlyCapturingStatesShowTheRedDot() {
    #expect(PillState.listening.showsCaptureDot)
    #expect(!PillState.settled(text: "x").showsCaptureDot)
}

@Test func latchedStateOffersCancelAndCommit() {
    #expect(PillState.latched.showsLatchControls)
    #expect(!PillState.listening.showsLatchControls)
}

@Test func settledStateExposesItsTextForCopying() {
    #expect(PillState.settled(text: "Ship it on Friday.").copyableText == "Ship it on Friday.")
    #expect(PillState.listening.copyableText == nil)
}

// The reason and the take are two different payloads. Spec 4.1 requires the pill to show
// the reason while the copy button hands back the words, so a refused take can be pasted
// by hand. A single field cannot express both.
@Test func anErrorShowsTheReasonButCopiesTheWords() {
    let state = PillState.error(message: "Password field. Copy to paste.",
                                text: "On my way, there in ten.")
    #expect(state.displayText == "Password field. Copy to paste.")
    #expect(state.copyableText == "On my way, there in ten.")
}

@Test func anErrorWithNothingToRecoverOffersNoCopy() {
    let state = PillState.error(message: "Could not start the microphone.", text: nil)
    #expect(state.displayText == "Could not start the microphone.")
    #expect(state.copyableText == nil)
}

@Test func transcribingShowsAWaveformButNoCaptureDotOrControls() {
    #expect(PillState.transcribing.showsWaveform)
    #expect(!PillState.transcribing.showsCaptureDot)
    #expect(!PillState.transcribing.showsLatchControls)
    #expect(PillState.transcribing.copyableText == nil)
}

@Test func theErrorStateShowsNoWaveformAndNoLatchControls() {
    let state = PillState.error(message: "x", text: "y")
    #expect(!state.showsWaveform)
    #expect(!state.showsCaptureDot)
    #expect(!state.showsLatchControls)
}

// Drives `.animation(value:)`. If same-case-different-payload compared equal, the pill
// would not animate between two settled takes.
@Test func statesOfTheSameCaseWithDifferentTextAreNotEqual() {
    #expect(PillState.settled(text: "A") != PillState.settled(text: "B"))
    #expect(PillState.error(message: "m", text: "A") != PillState.error(message: "m", text: "B"))
}

@Test func aZeroWidthBufferStillHasOneBar() {
    #expect(WaveformBuffer(barCount: 0).bars.count == 1)
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter MurmurUITests`
Expected: FAIL, `cannot find 'WaveformBuffer' in scope`.

- [ ] **Step 3: Write the pure types**

`Sources/MurmurUI/WaveformBuffer.swift`:

```swift
import Foundation

/// A fixed-width scrolling history of audio levels.
/// New samples enter at the end; the oldest falls off the front.
public struct WaveformBuffer: Sendable, Equatable {
    public private(set) var bars: [Float]

    public init(barCount: Int = 8) {
        bars = Array(repeating: 0, count: max(1, barCount))
    }

    public mutating func push(_ level: Float) {
        bars.removeFirst()
        bars.append(min(max(level, 0), 1))
    }

    public mutating func reset() {
        bars = Array(repeating: 0, count: bars.count)
    }
}
```

`Sources/MurmurUI/PillState.swift`:

```swift
import Foundation

public enum PillState: Sendable, Equatable {
    case hidden
    case listening
    case latched
    case transcribing
    case settled(text: String)
    /// `text` is the dictated words, kept so they can be copied out and pasted by hand
    /// when the injector refused to type them. Nil only when there is nothing to recover.
    case error(message: String, text: String?)

    public var showsWaveform: Bool {
        switch self {
        case .listening, .latched, .transcribing: return true
        default: return false
        }
    }
    public var showsCaptureDot: Bool {
        switch self { case .listening, .latched: return true; default: return false }
    }
    public var showsLatchControls: Bool {
        if case .latched = self { return true }; return false
    }
    /// What the pill renders. For an error that is the reason, not the words.
    public var displayText: String? {
        switch self {
        case .settled(let t):   return t
        case .error(let m, _):  return m
        default: return nil
        }
    }
    /// What the copy button puts on the clipboard. For an error that is the words,
    /// so a refused take can still be pasted by hand.
    public var copyableText: String? {
        switch self {
        case .settled(let t):   return t
        case .error(_, let t):  return t
        default: return nil
        }
    }
    public var isError: Bool { if case .error = self { return true }; return false }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter MurmurUITests`
Expected: PASS, 15 tests.

- [ ] **Step 5: Write the views**

`Sources/MurmurUI/WaveformView.swift`:

```swift
import SwiftUI

struct WaveformView: View {
    let bars: [Float]
    let scale: CGFloat
    private var barWidth: CGFloat { 3 * scale }
    private var barSpacing: CGFloat { 3 * scale }
    private let minHeightFraction: CGFloat = 0.14
    var body: some View {
        Canvas { ctx, size in
            let count = CGFloat(bars.count)
            let total = count * barWidth + (count - 1) * barSpacing
            var x = (size.width - total) / 2
            for bar in bars {
                let h = size.height * max(CGFloat(bar), minHeightFraction)
                let r = CGRect(x: x, y: (size.height - h) / 2, width: barWidth, height: h)
                ctx.fill(Path(roundedRect: r, cornerRadius: barWidth / 2), with: .color(.white))
                x += barWidth + barSpacing
            }
        }
        .frame(width: 84 * scale, height: 22 * scale)
        // Smooths each new sample into place. Without it the bars snap between amplitudes
        // 60 times a second and the waveform reads as noise rather than a voice.
        .animation(.linear(duration: 0.05), value: bars)
    }
}
```

`Sources/MurmurUI/PillView.swift`:

```swift
import SwiftUI

public struct PillView: View {
    let state: PillState
    let bars: [Float]

    // Geometry. The inset is derived, not chosen: a capsule's end cap is a semicircle of
    // radius height/2, so a circular control is concentric with it only when inset by
    // capsuleRadius - controlRadius. At 12pt the button centre sat 3pt inside the cap
    // centre, which read as a larger gap at the corners than above and below.
    /// Everything below is derived from this, so the concentric nesting survives a resize.
    /// Hand-tuning the numbers individually is how the inset drifted off the cap centre
    /// the first time.
    private let scale: CGFloat = 0.75

    private var height: CGFloat { 44 * scale }
    private var control: CGFloat { 26 * scale }
    private var capsuleRadius: CGFloat { height / 2 }
    private var inset: CGFloat { capsuleRadius - control / 2 }
    private var gap: CGFloat { 10 * scale }
    private var dotSize: CGFloat { 9 * scale }
    private var textSize: CGFloat { 15 * scale }
    private var glyphSize: CGFloat { 12 * scale }
    /// How far the halo grows. Kept inside `control` so it never touches the pill edge.
    private let pulseScale: CGFloat = 2.4
    private let pulseOpacity: CGFloat = 0.45

    /// Drives the capture dot's pulse. Set once when capture starts and left alone;
    /// `repeatForever` does the rest.
    @State private var pulsing = false

    let onCancel: () -> Void
    let onCommit: () -> Void
    let onCopy: (String) -> Void

    public init(
        state: PillState,
        bars: [Float],
        onCancel: @escaping () -> Void = {},
        onCommit: @escaping () -> Void = {},
        onCopy: @escaping (String) -> Void = { _ in }
    ) {
        self.state = state
        self.bars = bars
        self.onCancel = onCancel
        self.onCommit = onCommit
        self.onCopy = onCopy
    }

    public var body: some View {
        HStack(spacing: gap) {
            leading.frame(width: control, height: control)
            content
            if trailingExists { trailing.frame(width: control, height: control) }
        }
        .padding(.horizontal, inset)
        .frame(height: height)
        .background(Capsule().fill(Color(red: 0.06, green: 0.06, blue: 0.06)))
        .overlay(Capsule().strokeBorder(Color(white: 0.16), lineWidth: 1))
        // The pill's width changes on every state change, and it morphs rather than jumping.
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: state)
    }

    private var trailingExists: Bool { state.showsLatchControls || state.copyableText != nil }

    @ViewBuilder private var leading: some View {
        if state.showsLatchControls {
            button("xmark", Color(white: 0.23), .white, action: onCancel)
        } else {
            statusDot
        }
    }

    /// The status dot, and while capturing, a halo growing out of it.
    ///
    /// The halo is a second circle in the same red at low opacity that scales up and fades
    /// as it goes, so the pill reads as live at a glance without anything moving in the
    /// pill's own layout. It sits behind the dot in a fixed-size frame, so the growing
    /// circle never changes the pill's width.
    @ViewBuilder private var statusDot: some View {
        let capturing = state.showsCaptureDot
        let red = Color(red: 1, green: 0.23, blue: 0.19)

        ZStack {
            if capturing {
                Circle()
                    .fill(red)
                    .frame(width: dotSize, height: dotSize)
                    .scaleEffect(pulsing ? pulseScale : 1)
                    .opacity(pulsing ? 0 : pulseOpacity)
                    .animation(
                        .easeOut(duration: 1.4).repeatForever(autoreverses: false),
                        value: pulsing
                    )
            }
            Circle()
                .fill(capturing ? red : Color(white: 0.48))
                .frame(width: dotSize, height: dotSize)
        }
        .frame(width: control, height: control)
        .onAppear { pulsing = capturing }
        .onChange(of: capturing) { _, now in pulsing = now }
    }
    @ViewBuilder private var content: some View {
        // Cross-fade, not a cut. A frame captured from the reference recording shows the
        // waveform and the text both at partial opacity mid-transition.
        if state.showsWaveform {
            WaveformView(bars: bars, scale: scale)
                .transition(.opacity)
        } else if let text = state.displayText {
            Text(state.isError ? text : preview(of: text))
                .font(.system(size: textSize, weight: .medium))
                .foregroundStyle(state.isError ? Color(white: 0.72) : .white)
                .lineLimit(1)
                .transition(.opacity)
        }
    }
    @ViewBuilder private var trailing: some View {
        if state.showsLatchControls {
            button("checkmark", .white, .black, action: onCommit)
        } else if let text = state.copyableText {
            button("square.on.square", Color(white: 0.23), .white) { onCopy(text) }
        }
    }

    /// The first three words, then an ellipsis.
    ///
    /// The pill is a glance, not a document: it confirms that the right words were heard.
    /// The copy button still carries the whole take, so nothing is lost by showing less.
    /// Error messages are left whole, since a truncated reason is not a reason.
    private func preview(of text: String) -> String {
        let words = text.split(separator: " ", omittingEmptySubsequences: true)
        guard words.count > 3 else { return text }
        return words.prefix(3).joined(separator: " ") + "…"
    }

    private func button(
        _ name: String, _ bg: Color, _ fg: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                Circle().fill(bg).frame(width: control, height: control)
                Image(systemName: name).font(.system(size: glyphSize, weight: .bold)).foregroundStyle(fg)
            }
        }
        .buttonStyle(.plain)
    }
}
```

- [ ] **Step 6: Write the panel shell**

`Sources/MurmurUI/PillPanel.swift`:

```swift
import AppKit
import SwiftUI

/// What the dictation controller needs from a pill.
///
/// A protocol rather than the concrete panel so the controller can be tested against a
/// spy. Without this every test had to pass `pill: nil`, which left the entire pill
/// surface unobserved, including the half of the privacy rule where a refused take's
/// words survive only on screen.
@MainActor
public protocol PillPresenting: AnyObject, Sendable {
    func show(_ state: PillState)
    func updateLevel(_ level: Float)
    func hide()
}

@MainActor
public final class PillPanel: PillPresenting {
    private let panel: NSPanel
    private let model = PillModel()

    public init(barCount: Int = 8) {
        model.buffer = WaveformBuffer(barCount: barCount)

        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let root = PillHost(model: model)
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = [.preferredContentSize]
        panel.contentView = hosting
    }

    public func show(_ state: PillState) {
        model.state = state
        guard state != .hidden else { hide(); return }
        if state == .listening || state == .latched { model.buffer.reset() }
        reposition()
        panel.orderFrontRegardless()

        // The pill's width depends on its content, and SwiftUI has not laid the new state
        // out yet at this point, so the measurement above is the PREVIOUS state's size.
        // Without a second pass the pill keeps the old width and visibly sits off-centre
        // when it switches from a waveform to text.
        DispatchQueue.main.async { [weak self] in self?.reposition() }
    }

    public func updateLevel(_ level: Float) {
        model.buffer.push(level)
    }

    public func hide() {
        panel.orderOut(nil)
    }

    /// Bottom centre of whichever screen holds the mouse, 80pt above the bottom edge.
    private func reposition() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.layoutIfNeeded()
        // A zero fittingSize is the real hazard, not a nil contentView. SwiftUI may not have
        // laid out on the very first `show()`, and sizing the panel to zero makes it invisible
        // with no error anywhere.
        let measured = panel.contentView?.fittingSize ?? .zero
        let size = (measured.width > 1 && measured.height > 1)
            ? measured
            : NSSize(width: 320, height: 44)
        panel.setContentSize(size)
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - size.width / 2,
            y: frame.minY + 24
        ))
    }
}

@MainActor
final class PillModel: ObservableObject {
    @Published var state: PillState = .hidden
    @Published var buffer = WaveformBuffer()
}

private struct PillHost: View {
    @ObservedObject var model: PillModel

    var body: some View {
        PillView(
            state: model.state,
            bars: model.buffer.bars,
            onCopy: { text in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        )
        .fixedSize()
    }
}
```

- [ ] **Step 7: Run the whole suite**

Run: `swift test`
Expected: PASS.

- [ ] **Step 8: Commit**

```bash
git add Sources/MurmurUI Tests/MurmurUITests
git commit -m "feat: add dictation pill with scrolling waveform"
```

---

## Task 12: Wire it together

**Files:**
- Create: `Sources/Dictation/DictationController.swift`
- Create: `Sources/Dictation/DictationSettings.swift`
- Modify: `App/MurmurApp.swift`
- Test: `Tests/DictationTests/DictationControllerTests.swift`

**Interfaces:**
- Consumes: everything from Tasks 5 through 11.
- Produces: `@MainActor final class DictationController` with `init(transcriber:recorder:injector:writer:pill:settings:)` and `func handle(_ action: HotkeyAction) async`. This is the final task's deliverable.

- [ ] **Step 1: Write the failing test**

`Tests/DictationTests/DictationControllerTests.swift`. Fakes let the whole flow be tested with
no microphone, no models and no keyboard.

```swift
import Foundation
import Testing
import MurmurCore
import SpeechCore
import TextInjection
import HotkeyEngine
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
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter DictationTests`
Expected: FAIL, `cannot find 'DictationController' in scope`.

- [ ] **Step 3: Write the settings type**

`Sources/Dictation/DictationSettings.swift`:

```swift
import Foundation
import HotkeyEngine

public struct DictationSettings: Sendable, Equatable {
    public var key: HotkeyKey
    public var blockedBundleIDs: Set<String>
    public var vaultRoot: URL
    public var settledDisplaySeconds: TimeInterval
    /// How long a pill stays when it holds the only copy of a take.
    ///
    /// Long enough to notice it and reach the copy button, short enough not to nag. An
    /// earlier version never hid these at all, reasoning that the words existed nowhere
    /// else. True, but it left the pill on screen indefinitely, which is its own problem.
    public var recoverableDisplaySeconds: TimeInterval

    public static let defaultVaultRoot = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Documents/Murmur")

    public init(
        key: HotkeyKey = .default,
        blockedBundleIDs: Set<String> = [],
        vaultRoot: URL = DictationSettings.defaultVaultRoot,
        settledDisplaySeconds: TimeInterval = 2.5,
        recoverableDisplaySeconds: TimeInterval = 30
    ) {
        self.key = key
        self.blockedBundleIDs = blockedBundleIDs
        self.vaultRoot = vaultRoot
        self.settledDisplaySeconds = settledDisplaySeconds
        self.recoverableDisplaySeconds = recoverableDisplaySeconds
    }
}
```

- [ ] **Step 4: Write the controller**

`Sources/Dictation/DictationController.swift`. The two protocols exist so the controller can be
tested without hardware; `MicRecorder` and `VaultWriter` conform to them.

```swift
import AppKit
import AudioCapture
import Foundation
import HotkeyEngine
import MurmurCore
import MurmurUI
import SpeechCore
import TextInjection
import Vault

public protocol DictationRecording: Sendable {
    func start(onLevel: @escaping @Sendable (Float) -> Void) async throws
    func stop() async -> AudioSamples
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
    private let contextProvider: @Sendable () -> InjectionContext
    private let appNameProvider: @Sendable () -> String
    private let settledDisplaySeconds: TimeInterval
    private let recoverableDisplaySeconds: TimeInterval

    private var captureStartedAt: Date?
    private var hideTask: Task<Void, Never>?

    public init(
        transcriber: Transcriber,
        recorder: DictationRecording,
        injector: TextInjector,
        writer: DictationLogging,
        pill: (any PillPresenting)?,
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
        case .armThreshold:
            // Handled inside EventTapHotkeySource, which schedules the threshold and never
            // forwards this case. Listed so the switch stays exhaustive: if a later action is
            // added and genuinely needs the controller, the compiler will say so here.
            break
        }
    }

    private func beginCapture(state: PillState) async {
        guard captureStartedAt == nil else { return }
        hideTask?.cancel()
        captureStartedAt = Date()
        pill?.show(state)
        do {
            let pill = self.pill
            try await recorder.start { level in
                Task { @MainActor in pill?.updateLevel(level) }
            }
        } catch {
            captureStartedAt = nil
            await settle(.error(message: "Could not start the microphone.", text: nil))
        }
    }

    private func cancelCapture() async {
        guard captureStartedAt != nil else { return }
        // Cleared before the await, not after. `handle` is invoked from an independent Task
        // per hotkey event and is reentrant, so a press arriving during the drain would
        // otherwise see a take still in progress and be silently dropped.
        captureStartedAt = nil
        _ = await recorder.stop()
        pill?.show(.hidden)
    }

    private func commitCapture() async {
        guard let startedAt = captureStartedAt else { return }
        captureStartedAt = nil

        let samples = await recorder.stop()
        pill?.show(.transcribing)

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

        let text = transcription.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            pill?.show(.hidden)
            return
        }

        let context = contextProvider()

        // Words refused for a security reason must never reach the vault. Murmur
        // declining to type into a password box and then writing the same words to a
        // Markdown file that Obsidian indexes and Git tracks would defeat the guard
        // entirely. Benign refusals keep their text, because recovering a sentence the
        // injector could not deliver is the whole point of logging refused takes.
        let refusal: InjectionRefusal?
        if case .refuse(let r) = InjectionGuard.decide(context) { refusal = r } else { refusal = nil }
        let loggedText = (refusal?.isSecurityContext == true)
            ? "[redacted: refused in a password context]"
            : text

        var take = DictationTake(
            startedAt: startedAt,
            text: loggedText,
            appName: appNameProvider(),
            appBundleID: context.frontmostBundleID,
            confidence: transcription.confidence
        )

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
        } catch {
            vaultFailed = true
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
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `swift test --filter DictationTests`
Expected: PASS, 15 tests.

- [ ] **Step 6: Run the whole suite**

Run: `swift test`
Expected: PASS, all targets.

- [ ] **Step 7: Wire the app**

`App/MurmurApp.swift`:

```swift
import AppKit
import AudioCapture
import Dictation
import HotkeyEngine
import MurmurUI
import SpeechCore
import SwiftUI
import TextInjection
import Vault

@main
struct MurmurApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("Murmur", systemImage: "waveform") {
            MenuContent(delegate: delegate)
        }
    }
}

/// The menu's contents, as a View holding the delegate with `@ObservedObject`.
///
/// Reading `delegate.status` directly inside the `MenuBarExtra` builder compiles and runs
/// but does not re-render: the menu kept showing "Starting…" while dictation was working
/// perfectly, which is precisely the "app lies about its own state" failure the status
/// line exists to prevent. An explicit `@ObservedObject` in a child view establishes the
/// subscription that the scene-level read does not.
private struct MenuContent: View {
    @ObservedObject var delegate: AppDelegate

    var body: some View {
        Text(delegate.status)
        Divider()
        Button("Grant Accessibility…") {
            EventTapHotkeySource.requestAccessibilityPermission()
        }
        Button("Open vault folder") {
            NSWorkspace.shared.open(DictationSettings.defaultVaultRoot)
        }
        Divider()
        Button("Quit") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    private var hotkeySource: EventTapHotkeySource?
    private var controller: DictationController?
    private var permissionPoll: Timer?
    private let settings = DictationSettings()

    /// What the menu bar says about itself. A dictation app that silently does nothing is
    /// indistinguishable from a broken one, so the menu always states the real situation.
    @Published private(set) var status = "Starting…"

    func applicationDidFinishLaunching(_ notification: Notification) {
        start()
    }

    private func start() {
        guard EventTapHotkeySource.hasAccessibilityPermission else {
            status = "Waiting for Accessibility permission"
            EventTapHotkeySource.requestAccessibilityPermission()
            // Poll rather than requiring a relaunch. Previously the app returned here and
            // nothing ever observed the grant, so granting permission left it permanently
            // dead with the menu still claiming the hotkey worked.
            permissionPoll?.invalidate()
            permissionPoll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
                guard EventTapHotkeySource.hasAccessibilityPermission else { return }
                timer.invalidate()
                Task { @MainActor in self.start() }
            }
            return
        }
        permissionPoll?.invalidate()
        permissionPoll = nil

        let transcriber = ParakeetTranscriber(version: .englishOnly)
        let blocked = settings.blockedBundleIDs

        let controller = DictationController(
            transcriber: transcriber,
            recorder: MicRecorder(),
            injector: CGEventInjector(),
            writer: VaultWriter(root: settings.vaultRoot),
            pill: PillPanel(),
            contextProvider: { CGEventInjector.currentContext(blockedBundleIDs: blocked) },
            appNameProvider: {
                NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
            },
            settledDisplaySeconds: settings.settledDisplaySeconds
        )
        self.controller = controller

        // Pay the model load cost now, so the first take is not slow.
        Task { try? await transcriber.prewarm() }

        let source = EventTapHotkeySource(key: settings.key) { action in
            Task { @MainActor in await controller.handle(action) }
        }
        do {
            try source.start()
            hotkeySource = source
            status = "Hold \(settings.key.displayName) to dictate"
        } catch {
            // The tap's error explains why it could not be created. Swallowing it leaves a
            // silently dead app, which is the worst failure this product has.
            status = "Dictation unavailable: \(error.localizedDescription)"
        }
    }
}
```

- [ ] **Step 8: Build and launch**

```bash
xcodegen generate
xcodebuild -project Murmur.xcodeproj -scheme Murmur -configuration Debug build
open "$(xcodebuild -project Murmur.xcodeproj -scheme Murmur -configuration Debug \
  -showBuildSettings | awk '/ BUILT_PRODUCTS_DIR /{print $3}')/Murmur.app"
```

Grant Accessibility and Microphone when prompted, then relaunch.

- [ ] **Step 9: Verify by hand**

This is the acceptance test for the whole plan. Work through every row.

| Check | Expected |
|---|---|
| Hold the key in TextEdit, say "On my way", release | Pill appears bottom-centre with a red dot, waveform reacts to your voice, text is typed at the cursor |
| Waveform while silent | Bars collapse toward dots |
| Waveform while speaking | Tall bars scroll across |
| Double-tap the key, speak, press once more | Latched pill with X and check, then the text lands |
| Hold, then press Escape | Nothing typed, pill disappears |
| Hold in Chrome, Slack, Terminal, Xcode | Text lands in all four |
| Focus a password field and hold | Nothing typed. Pill reads "secure input is enabled" |
| `cat ~/Documents/Murmur/dictation/$(date +%F).md` | Every take present, header written once, refused takes marked "not inserted" |
| Quit and relaunch, dictate again | Still works. Accessibility was not dropped |

- [ ] **Step 10: Commit**

```bash
git add Sources/Dictation Tests/DictationTests App
git commit -m "feat: wire dictation flow end to end"
```

---

## Self-review

Run after completing all tasks.

**Spec coverage.** Every Plan 1 requirement in the spec maps to a task:

| Spec section | Task |
|---|---|
| 3.1 SpeechCore, `Transcriber` protocol, Parakeet + Apple fallback | 6 (Apple fallback deferred to Plan 2; Parakeet default shipped) |
| 3.2 AudioCapture, mic path | 7 |
| 3.4 TextInjection, Unicode primary, guards | 8 |
| 3.5 Refinery | **Plan 2**, deliberately out of scope |
| 3.7 Vault, dictation log format, folder layout | 10 |
| 4.1 Pill: states, scrolling waveform, palette, motion | 11 |
| 6 Phase 0 spikes | 2, 3, 4 |

**Known deferrals, all deliberate:** the Apple `SpeechTranscriber` fallback, the pasteboard
injection fallback, the security-scoped bookmark for the vault folder, and a Settings window.
Each belongs to a later plan and none blocks daily use of what Plan 1 delivers.

**Type consistency.** `Transcription`, `AudioSamples`, `DictationTake`, `InjectionContext`,
`InjectionDecision`, `HotkeyAction`, `PillState` and `WaveformBuffer` are each defined once and
referenced with identical spelling everywhere downstream.
