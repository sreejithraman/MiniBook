# Testing MiniBook

Start with [the checks for your change](../CONTRIBUTING.md#choosing-checks). The
[build instructions](../README.md#building) cover a clean checkout. Use a simulated scenario
unless the question depends on a real server. Report the revision, target, result and gaps.

## Local settings

[.env.example](../.env.example) lists the local settings. Environment variables override the
ignored `.env`. Use `Scripts/env.sh check KEY` to check presence without revealing a value.
Keep `load` output private. For signing, the main app and widget need separate profiles
covering their shared App Group. [Dev apps](#dev-apps) have their own identifiers.

## Unit tests

On a Mac, `Scripts/test.sh --filter SwiftSRTPTests` runs one suite. Omit the filter for all
package tests. The wrapper clears the live host unless given `--live`. After dependency
resolution the local tests need no external network. Use `MINIBOOK_STRESS=1` for longer
race tests and `SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH` to limit concurrency.

Prefer a controlled clock, scripted peer or seeded network impairment to a sleep. Every back
end must pass `RemoteDesktopConformance`. Test malformed and truncated messages. For SSH tests
a time limit alone can still hang because cancellation waits for blocking work. Bound socket
waits, use `.closesConnectionsWhenCancelled` with `.timeLimit` and await a potential hang
through `settled(_:within:)`. Detached tasks lose the task-local session tracking.

## Native libraries

SwiftPM resolves static XCFrameworks for arm64 macOS, iOS devices and iOS Simulator. The SSH
and VNC wrappers link the same OpenSSL library. Their C shims build alongside the Swift wrappers,
so a change to a shim does not require a new native release.

For a dependency upgrade, update the release tag and commit in `Scripts/native/sources`. Check
the configuration headers in that directory and the source lists and flags in
`Scripts/build-deps.sh` against the new release. Run the **Native libraries** workflow or, on
an Apple silicon Mac with Xcode and XcodeGen, run both commands from the project root.

```
Scripts/build-deps.sh
Scripts/test-deps.sh
```

The test script verifies `Artifacts/Native/SHA256SUMS` and sets `MINIBOOK_TEST_NATIVE=1` for
its child processes so the manifest uses the local archives. It runs the package tests and links
the unsigned Release app for device and simulator. The workflow keeps the tested files as its
`Native` artifact. It has no publication credentials.

For a new dependency release, publish the four tested ZIPs, `NativeSources.tar.gz` and
`SHA256SUMS` together under a new prerelease tag. Keep existing release assets intact so
older checkouts can resolve their pins.

To adopt a published release, verify its archives, update `nativeRelease` and the four
checksums in `Package.swift`, then run `Scripts/test.sh` from a fresh checkout. To rebuild
without fetching anything, extract `NativeSources.tar.gz` and run
`Source/Scripts/build-deps.sh --offline`.

## Launch arguments

For a seeded High Performance session launch the installed build with
`-MiniBookUITestMode -MiniBookScenario hp -MiniBookAutoConnect`. Omit auto-connect to inspect
the library. UI test mode fixes the clock and disables animations, so omit it for motion checks.
[ScenarioCatalog](../Packages/MiniBookKit/Sources/MiniBookKit/Scenarios.swift) includes
`controls`, `standard`, `vnc`, `ssh`, `omarchy` and failure cases.
[AppEnvironment](../Packages/MiniBookKit/Sources/MiniBookKit/AppEnvironment.swift) parses
the overrides. `-MiniBookDiagnostics` exposes input and zoom in the remote display's accessibility
value. UI test mode enables it automatically.

## UI tests and screenshots

Follow the host's device rules and use an assigned simulator that runs arm64 builds.
Run Xcode builds and signing on a Mac. When working across machines, use the same source
revision and separate build directories. Check that the intended build succeeded before launch.
Never erase a device to clear app state. Release borrowed devices and leave other sessions intact.

On a shared Mac give the suite your booted simulator. Omit `--set` for Xcode's default device set.

```sh
Scripts/ui-test.sh --device <udid> --set <device set> -only-testing:MiniBookUITests/SessionFlowTests
```

The assigned simulator retains earlier state. Without `--device`, the script manages its own
iPhone and iPad clones, quits DeviceHub and changes clipboard sync. Quitting DeviceHub can shut
down other simulators. Reserve that mode for an exclusive Mac. `--pause-vms` can shut down guests.
Clipboard sync can echo a test write back as a user copy. Check load, swap and clipboard settings
before trusting a timing or clipboard failure.

Check the named tests and skips in `Artifacts/ui-tests/`. Live, store, external display and
system surface tests are opt-in. Xcode strips `TEST_RUNNER_` from variables passed to the runner.
Use the host's capture tools for assigned devices. `Scripts/screenshots.sh` selects a matrix by
name and changes device settings, so reserve it for isolated test environments. Compare captures
with [contact-sheet.swift](../Tools/contact-sheet.swift) on a Mac. Check each source image too,
as unreadable files are omitted. [Store artwork](app-store-assets.md) has separate requirements.

### Interaction checks

- Exercise the affected flow at its narrowest width, with larger text and on both phone and
  tablet for broad changes. Check overlays against bright and dark desktops, both appearances,
  VoiceOver labels and values, hit targets and stable identifiers. After changing localised
  strings, build, run `Scripts/sync-string-catalogs.py` and review its diff.
- Try gesture cancellation, crossing control boundaries and switching input modes. Check focus
  and session continuity through folds. Reproduce a freeze or crash with the triggering steps,
  OS, build and blocked thread or first relevant frames. Check for memory pressure after
  `EXC_RESOURCE`. Compare a second runtime or plain system control for simulator-only failures.
  Verify fixes in a fresh build and remove temporary instrumentation.

### Siri, Shortcuts, widgets and Control Center

`SystemSurfaceChecks` needs a clean disposable simulator with widgets, Siri and search enabled.
It adds two computers, a widget and a control and leaves them in place. Set
`TEST_RUNNER_MINIBOOK_SYSTEM_SURFACES` to a private screenshot folder and run the suite in
order. Reinstall the app after widget changes because `test-without-building` can reuse it.

### The iPhone Duo simulator

`-MiniBookFoldOverride docked|book|open` checks layout only. On iPad, `open` stands in for a flat
Duo on its side. To check animated handover, use a supported fold control with
`-MiniBookScenario empty -MiniBookAutoConnect -MiniBookDiagnostics`. Turn a half-open book
into laptop pose. Check the demo fits above the fold and `remote-display` keeps keyboard focus
before tapping anything. Rotate back and check that the trackpad sits across the hinge.

On iOS 27.2 the simulator starts closed. DeviceHub controls the pose and rotation.
`XCUIDevice.shared.orientation` is ignored and XCUITest touches can miss in laptop pose.
The inner display is `primary-1`, the outer `primary`. If the host can't change the pose,
record that gap. A simulated fold cannot prove a hardware transition.

### What simulators cannot do

- Hardware key presses from XCUITest (`typeKey`) never arrive on the iPhone Duo simulator with iOS 27.1,
  in Safari either. `typeText` works. A test that needs such a key checks what it can there, then
  skips (`requireHardwareKeys`). Run it on another simulator too. Later versions haven't been checked.
- XCUITest has no gesture that keeps one finger down while another taps. Its private event synthesiser
  adds taps of its own and moves fingers it was told to keep still, so chords on the Mac keyboard and on
  the bar above the system keyboard are covered by the package's `HeldModifierTests`.
- The iOS 27.0 iPad simulator crashes while tiling windows; `testDroppingFromTheFilesAppOntoTheMac`
  runs on an iOS 26 iPad.
- Simulators share this Mac's network ports, so only one of them, or `minibookctl`, can hold a
  High Performance session at a time. The others get Standard.
- A simulator has no passcode, so iOS never hides what a widget or a control marks as private there.
  Whether the computers' names hide on the Lock Screen and in Control Center needs a locked device.
- A hinge at an angle DeviceHub's poses do not offer, a real external monitor, HDR, a hardware
  keyboard on a Duo and hardware HEVC 4:4:4 decoding need a device.

## On a device

Use an authorised device and matching profiles. Keep identifiers and signing material private.
Only the owner can unlock the device or approve trust. Report profile mismatches without changing
the developer account. Never delete a TestFlight installation to install a branch build.
That loses the saved computers.

For development on a connected device without a conflicting installation, generate the Xcode
project first. On a Mac, [install-on-device.sh](../Scripts/install-on-device.sh) builds, installs
and launches. A locked device can refuse launch after a successful install. For a tested unsigned
archive, use `Scripts/sign-archive.sh check device` before `Scripts/sign-archive.sh device <archive>`.

### Dev apps

`Scripts/dev-build.sh archive --label <label>` creates an unsigned archive in `Artifacts/dev`
for installation alongside TestFlight. Each label keeps one of four slots on this Mac.
Releasing a slot lets a later label inherit that installation's saved computers. Check
`Scripts/dev-build.sh list` before reusing a slot.

Export with development or ad hoc profiles covering the device and the printed app and widget
IDs. Dev apps have no App Group, so widgets and controls cannot find computers. Siri and
Shortcuts still can.

## Live tests

Only connect with permission for the target and effects. Follow the
[live session precautions](../.agents/skills/live-testing/SKILL.md) before running any viewer.
Check [test machine requirements](test-machines.md) first. Connections can wake a Mac.
Tests replace clipboards on the remote and test Macs and can write to the desktop and Downloads.

A person can provision a Mac profile in their terminal with `Scripts/set-test-host.sh`.
Use the profile wrapper and session lock shown in the precautions. The wrapper filters configured
values in output. Files, result bundles, clipboard text and additional accounts or VNC credentials
can still contain private data. Keep them out of shared logs, replies and Git.

- `Scripts/test.sh --live` serialises package tests. A second account is needed for session
  selection and a separate VNC server for non-Mac tests.
- Build live UI tests into an isolated `DerivedData/` first. `Scripts/live-ui-test.sh` can
  return success after a failed test. Verify the named XCTest result and fresh evidence.
  `Scripts/live-app-checks.sh` also checks the host over SSH, can print clipboard contents
  and shuts down the supplied simulator even if already booted. Use only a disposable target
  whose shutdown is permitted and keep output private. Background tests can interrupt the
  host's sharing agent. Confirm those effects first.
- To seed a disposable simulator for real sessions, run `Scripts/add-test-computers.sh <udid>`
  under the wrapper where the host permits it. It installs the app, adds saved computers
  and leaves the simulator running. Simulated scenarios need none of this setup.
- `LiveSystemKeyCheck` changes volume, brightness and system UI and saves screen images.
  Run it only when requested. `MINIBOOK_SYSTEM_KEY_UNDO=0` can leave a toggle changed.
  Check its restoration settings and verify the host afterwards. Missing readings or an
  unsettled screen can prevent a conclusive result.

## Protocol investigations

Start with [observations and open questions](protocol/apple-screen-sharing.md). Distinguish
observations from inference and third-party reports. Prefer a fixture or `ScriptedMac` before
a live experiment. Vary one input at a time, record OS and hardware differences and verify
the outcome on the host. Document findings and ruled-out explanations in the reference.
Add a parser test, scripted exchange or live test. Sanitise captured fixtures, including
compressed data, and retest them. Discard temporary traces. Respect licences and use
incompatible implementations only as references.

[Research helpers](../Tools/protocol-research) include `pointer-rate.py` for heuristic counts
and `dyldread.c` for Mac framework strings. `host-input.swift` sends real mouse and keyboard
events on the Mac. It needs permission and exclusive use of the desktop. Synthetic events can
differ from hardware input.

## minibookctl

Build with `swift build --product minibookctl`. Run without arguments for usage. Apply the
live precautions to real connections. Keep `--timeout` longer than `--seconds`. The proxy
bypasses the watchdog. Supervise it separately, keep plaintext recordings and logs private
and close your viewer and proxy afterwards. The interesting exchange is often in the second
connection. Compare performance over several seeds with motion on the desktop.

## Debugging against a Mac

- The Mac logs every step of a Screen Sharing session:
  `/usr/bin/log show --last 2m --predicate 'process == "screensharingd" OR process == "ScreensharingAgent"'`.
  Over SSH use the full path: `log` is a zsh builtin.
- For High Performance, the Mac's media engine logs the stream configuration, each RTCP report it
  reads and its rate controller's state: `--predicate 'process == "avconferenced"'`.
- On a busy host (several simulators booted alongside a Mac VM) logins slow down and High
  Performance sessions time out; check the load before trusting a live timing result.
- Check what the Mac received on the Mac (`pbpaste`, files on disk, typed text), not in the client.
- A wrong account and a wrong password look alike, and so does an account that may not use Screen
  Sharing.

## Continuous integration and releases

[Build](../.github/workflows/build.yml) selects Mac jobs by [changed paths](../.github/scripts/pr-scope.sh).
In particular, a PR confined to `.agents/` can skip Mac checks even for executable helpers.
Test changed commands separately with a safe fixture. A draft starts no Mac job. Nor does a push
that `main` has already moved past, if the newer commit has a Build of its own.
Only `main` can deliver a beta. See
[releases](releases.md) for signing, local iPhone passes and recovery.

### When GitHub has no Mac for a pull request

The repository's owner can do the archive job's work locally. The script runs the pull request's code
with access to the owner's sign-ins, so review it first.

```sh
Scripts/record-local-pass.sh --pull-request <number>
```

In a clean checkout of the proposed merge, it makes the unsigned archive, checks the string catalogs and,
unless only the app changed, runs the package tests. If all of it passes, it posts `Archive (local)` on
that merge commit and re-runs `test` if that had failed. It refuses drafts, forks and any Xcode but a
stable 27.1 or later.

[Build's `test` check](../.github/scripts/check-local-pass.sh) requires both of the following.

- The owner's newest status on the exact commit being tested passes. To withdraw it, record a newer
  status in the same context with another state.
- Wherever the archive job took a Mac, in any Build of the pull request's head, it passed. A failure
  or a job stopped partway needs a new commit. Why a job never got a Mac doesn't matter.

If GitHub can't tell, `test` fails. `main` never accepts this pass, as TestFlight gets GitHub's archive.
