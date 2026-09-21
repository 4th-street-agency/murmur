# Getting Murmur onto your iPhone through TestFlight

The app is built and runs. What is left needs an Apple Developer account, which is
yours and cannot be done from this machine: there is no signing identity, no
provisioning profile and no Apple ID signed in to Xcode here.

Everything below is a one-time setup. After it, shipping a new build is one command
and one click.

## What you need first

**An Apple Developer Program membership**, $99 a year. If you are not already enrolled,
start this before anything else: approval usually takes a day and can take longer, and
nothing else can proceed without it. developer.apple.com/programs

## 1. Sign Xcode in

Xcode → Settings → Accounts → **+** → Apple ID. Sign in with the account that holds the
membership.

Then find your Team ID: the same Accounts pane shows it beside the team name, or it is
under Membership at developer.apple.com/account. It is ten characters, like `A1B2C3D4E5`.

## 2. Tell the build which team

    export MURMUR_TEAM_ID=A1B2C3D4E5

Put it in your shell profile so it survives a new terminal. The project already reads it;
nothing else needs editing.

## 3. Make the app record

App Store Connect → Apps → **+** → New App.

| Field | Value |
|---|---|
| Platform | iOS |
| Name | Murmur |
| Bundle ID | `com.isaacwinters.murmur.phone` |
| SKU | anything, `murmur-phone` is fine |

The bundle ID has to match exactly or the upload is refused. If it is not in the dropdown,
register it first under Certificates, Identifiers & Profiles → Identifiers.

## 4. Build and upload

    ./scripts/archive-phone.sh --upload

That archives, preflights, signs and sends the build. Leave off `--upload` to stop after
signing and get an `.ipa` to inspect.

The first run creates your distribution certificate and the App Store provisioning
profile automatically. Neither needs a registered device. Then: **Distribute App** →
**TestFlight Internal Only** → Next through the defaults → Upload.

Internal testing does not need Beta App Review, so the build is usable within about
fifteen minutes of processing. Add yourself as an internal tester in App Store Connect →
your app → TestFlight → Internal Testing, and install the TestFlight app on the iPhone.

## Why the script pins a release Xcode

App Store Connect refuses any build made by a beta Xcode: "Unsupported SDK or Xcode
version". This machine has the beta selected by `xcode-select`, so the first upload failed
after a complete build and a complete upload, which is the most expensive place to find
out. The script now points `DEVELOPER_DIR` at `/Applications/Xcode.app` for its own run
rather than changing `xcode-select`, which is a machine-wide setting belonging to whoever
set it.

## Why the script archives unsigned and signs afterwards

It looks backwards and is not. `xcodebuild archive` with automatic signing demands an iOS
App *Development* profile, and Apple will not issue one to a team with no registered
devices, so a team that has never had a device plugged in cannot archive at all, even for
a destination where no device is involved. Overriding the signing identity does not help:
it conflicts with automatic signing.

Exporting takes a different path. `-exportArchive` with method `app-store-connect` wants a
distribution certificate and an App Store profile, neither tied to a device, and
`-allowProvisioningUpdates` creates both. Measured here: the archive failed with "your team
has no devices", and the export of the same unsigned archive succeeded and produced a
build signed `Apple Distribution: Isaac Winters (TDJM7B2GDG)` carrying
`beta-reports-active`, which is the TestFlight entitlement.

## What has been checked for you

The archive itself has been run here, without signing, so nothing outside signing can
fail when you run it. `scripts/preflight-phone.sh` checks the bundle against what App
Store Connect refuses uploads over, and it currently passes: bundle id, version, build
number, the nested icon key, `LSRequiresIPhoneOS`, export compliance, minimum OS, the
microphone string, and an app icon that is 1024x1024 with no alpha channel.

Export compliance is answered in the bundle, so App Store Connect will not stop and ask
about encryption on each upload.

## Known first-run behaviour

- **The speech model is a 451MB download** on first launch. The app says so on screen
  while it happens. Do it on Wi-Fi.
- **Summaries need Apple Intelligence turned on** (Settings → Apple Intelligence & Siri)
  and its model downloaded. Until then the Summary tab says so rather than failing
  silently.
- **Notes are saved inside Murmur** by default, visible in the Files app. To share a vault
  with the Mac, open Settings in the app and choose the same synced folder the Mac uses.

## What is not verified yet

Honest list, so nothing is a surprise:

- Transcription of real speech on real hardware. Parakeet downloads and loads on the
  simulator, which is good evidence but not proof of the phone's memory budget.
- The on-device summary. The simulator has no Apple Intelligence assets at all, so this
  could not be exercised there.
- Recording surviving the screen locking. The background audio mode is declared; whether
  it behaves is a device question.
- A security-scoped bookmark surviving a relaunch against a real file provider.
