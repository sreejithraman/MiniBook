# Testing

Run `Scripts/bootstrap.sh` to generate the app project. Package tests and `minibookctl` work
directly from a fresh checkout. The first build needs network access to resolve dependencies.
In the commands, replace each `<…>` with a value. `xcrun simctl list devices available` lists
the simulators and their identifiers.

## Local settings

Scripts read the settings that belong to one person's set-up from `.env` at the root of the clone,
which git ignores. `.env.example` lists the keys; a variable set in the environment wins over the file.

| Key | What it is | Used by |
|---|---|---|
| `MINIBOOK_DEVELOPMENT_PROFILE` | path to a development profile that covers `world.sree.minibook` and the device | building for a device, `Scripts/sign-archive.sh device` |
| `MINIBOOK_WIDGETS_DEVELOPMENT_PROFILE` | the same for the widget extension, `world.sree.minibook.widgets` | the same |
| `MINIBOOK_DEVICE` | the device's UDID | the same |
| `MINIBOOK_DISTRIBUTION_PROFILE` | path to an App Store profile for `world.sree.minibook` | `Scripts/sign-archive.sh upload` |
| `MINIBOOK_WIDGETS_DISTRIBUTION_PROFILE` | path to an App Store profile for `world.sree.minibook.widgets` | the same |
| `MINIBOOK_ASC_KEY`, `MINIBOOK_ASC_ISSUER` | path to an App Store Connect API key (`AuthKey_<key id>.p8`) and its issuer ID; `MINIBOOK_ASC_KEY_ID` when the file name does not give the key ID | the same |
| `MINIBOOK_TEST_HOST_PROFILE` | the keychain profile `Scripts/with-test-host.sh` uses without `--profile` | live tests |

```
Scripts/env.sh set MINIBOOK_DEVELOPMENT_PROFILE ~/Downloads/MiniBook_Development.mobileprovision
Scripts/env.sh set MINIBOOK_DEVICE --connected [model]    # the iPhone or iPad that is connected
Scripts/env.sh check MINIBOOK_DEVELOPMENT_PROFILE MINIBOOK_WIDGETS_DEVELOPMENT_PROFILE MINIBOOK_DEVICE
```

`Scripts/env.sh` prints no values, so it can be run where its output is shared. A profile's team and
UUID are read from the profile itself. Every profile must allow the App Group
`group.world.sree.minibook`, which the app shares with its widgets.

## Unit tests

```
Scripts/test.sh
```

This runs `swift test` once for the [root package](../Package.swift) on an Apple silicon Mac.
Pass a filter to run just one module or test, e.g. `Scripts/test.sh --filter SwiftSRTPTests`.
The script clears the live host unless given `--live` and limits concurrency to the Mac's core
count. Override `SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH` to tune it on a busy machine.

The tests share the Mac with whatever else it runs. Wait for an event, not a length of time, and
give the app a clock that counts turns or stands still (`TurnClock` and `StillClock` in
`MiniBookKitTests`) or limits only a silent server reaches (`AppleScreenSharingBackend.patient`).

A test that hunts a rare race runs a short version by default. `MINIBOOK_STRESS=1` runs it in full,
for example 300 SSH commands instead of 30:

```
MINIBOOK_STRESS=1 Scripts/test.sh --filter manyShortCommandsAllComeBack
```

After SwiftPM resolves the dependencies, the local tests need no external network. Protocol code is
tested against recorded fixtures and scripted servers (`ScriptedMac` for Apple's protocol, a scripted
RFB server for LibVNCClient, an `sshd` on the loopback interface for SSH), and network conditions
are simulated with a seeded impairment layer. Every back end also has to pass the conformance suite in
`RemoteDesktopConformance`.

On macOS a thread blocked on a socket can sleep through the data or the end of the stream it waits
for, so test code bounds every wait on a socket and then tries again. `SwiftSSH2TestSupport` does this
with 100 ms timeouts: `SocketTransport` (the transport of `SSHSessionTests`, `SFTPClientTests`,
`LiveSSHTests` and `TestSocketTests`), `EchoServer`, and `connectedSocket` and `sendAll` for a test
that works on a raw socket. Give a suite that uses sockets a `.timeLimit`. A time limit only cancels a
test and then waits for it, and some single exchanges with a connected `SSHSession` (a login, opening
a channel or SFTP, one SFTP request) carry on through cancellation. So SSH suites also take
`.closesConnectionsWhenCancelled`, which aborts the test's sessions and closes its `SocketTransport`s
when the test is cancelled or ends. It finds sessions however they connect, including those of
`SSHConnectionTests` and `SSHEndToEndTests`, which go through `TCPByteStream`, but only sessions
connected from the test's task or a task that inherits its task-local values, not a detached one. A
test of a hang awaits its work through `settled(_:within:)`, so that it fails rather than hangs when
what it tests is broken.

For tests that need an already logged-in session, `LocalSSHServer.login()` gives the handshake and
login a shared 20 seconds per attempt. A timeout or failed handshake gets a fresh connection, up
to three attempts in all. A rejected key or a failure after login fails the test immediately.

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

## UI tests and screenshots

UI tests run the app against a simulated back end, so they need no computer to connect to. Run the
whole suite on an iPhone and on an iPad simulator with `Scripts/ui-test.sh`, which takes about half
an hour for each:

```
Scripts/ui-test.sh                      # builds, then runs the suite on the iPhone and on the iPad
Scripts/ui-test.sh --pause-vms iphone   # one device; UTM's running virtual machines stopped meanwhile
Scripts/ui-test.sh --no-build ipad -only-testing:MiniBookUITests/SessionFlowTests/testKeyboardAccessory
```

A failure from this script is the test's or the app's, not left-over state. It keeps its own
simulators, named "MiniBook UI Tests …", and gives each run a fresh clone of a template that has
been through its first boot, so nothing from an earlier run, another test or someone's own use of a
simulator carries over. Results are kept in `Artifacts/ui-tests/<device>/`; open one in Xcode for a
failure's screenshots.

On a Mac that others use, give the script a booted simulator of your own, such as one leased from
simlock, and the folder of its device set if that isn't Xcode's:

```
Scripts/ui-test.sh --device <udid> --set <device set> -only-testing:MiniBookUITests/SessionFlowTests
```

It then makes, boots, shuts down and deletes no simulator, and leaves DeviceHub and this Mac's
clipboard settings alone. The simulator has to be booted already: `xcodebuild` boots one that isn't.
Without a fresh clone, what an earlier run left on the simulator stays. Another run is refused only on
the same simulator, but runs from one checkout share its build, so start a second with `--no-build`.

What the script cannot control on its own simulators, it checks:

- Run one UI test run at a time, with no other simulator booted. Two simulators, or one beside a
  virtual machine, make a Mac with 16 GB swap, and taps and waits then outlast the tests' timeouts.
  The script refuses a second run and warns about booted simulators and about swap in use.
- `--pause-vms` saves and stops a UTM virtual machine that can save its state, and asks one that
  cannot to shut down; both are started again when the run ends. A VNC server inside a guest that
  shut down has to be started again by hand.
- DeviceHub copies every booted simulator's clipboard to this Mac's and back. The copy coming back
  moves the simulator's change count after the app's own write, so the app takes it for the user's
  copy, and the tests' text lands on this Mac's clipboard. DeviceHub reads its
  `pasteboardSyncEnabled` setting only at launch, so the script quits it, turns the sync off for the
  run, and afterwards restores the setting and opens DeviceHub again. Quitting DeviceHub shuts down
  the simulators it was showing. Simulator.app syncs too: the script warns while it is open.
- The script waits for the Mac's load to fall below one and a half times its number of cores before
  it starts the tests.
- The iPhone Duo is not in the script's matrix, because its simulator loses hardware keys (see below).

```
Scripts/screenshots.sh                  # every screen, light and dark, on each simulator in the review matrix
Scripts/screenshots.sh "iPhone Duo"     # only devices whose name contains the argument
Scripts/external-display.sh <simulator udid> <label>   # attaches a monitor to the simulator and checks each mode
```

Screenshots are written to `Artifacts/screenshots/<device>/`.

The pictures for the App Store are made differently, from real sessions:
[App Store assets](app-store-assets.md).

The live tests, the manual set-up, the App Store captures, the external display test, the system
surface checks and the pasteboard measurement in the same test target skip themselves unless their
environment variables are set.

`xcodebuild` passes a variable to the tests only when its name starts with `TEST_RUNNER_`, which it
strips: `TEST_RUNNER_MINIBOOK_TEST_HOST=… xcodebuild test …`. The scripts do this.

### Siri, Shortcuts, widgets and Control Center

`SystemSurfaceChecks` drives the live app from outside: it adds two computers that cannot be
reached, runs Connect to Computer and Disconnect from the Shortcuts app, adds the Computers widget
to the Home Screen and a Connect control to Control Center, and taps each. Its tests run in
order and save a screenshot of every step:

```
TEST_RUNNER_MINIBOOK_SYSTEM_SURFACES=Artifacts/screenshots/system xcodebuild test \
    -project MiniBook.xcodeproj -scheme MiniBook -destination 'id=<simulator udid>' \
    -only-testing:MiniBookUITests/SystemSurfaceChecks
```

Use a simulator with widgets, Siri and search turned on, on which MiniBook was uninstalled first,
since the tests add to its library and leave the widget and the control in place. `xcodebuild
test-without-building` does not reinstall the app: install it with `simctl install` after a
change to the widgets.

### The iPhone Duo simulator

The simulator boots closed, showing its outer display. DeviceHub
(`Xcode.app/Contents/Applications/DeviceHub.app`) opens and turns it with the buttons under the
device: rotate, then closed, half open and open. These steps use DeviceHub on macOS with the
iOS 27.2 simulator. `simctl` has no command for either action.

- `xcrun simctl io <simulator udid> screenshot --display=primary-1 <file>` captures the inner
  display once the device is open: 2853 × 2007 pixels on its side, 2007 × 2853 upright.
  `--display=primary` is the outer display, 1398 × 2034.
- The simulator ignores `XCUIDevice.shared.orientation`, open or closed. Turn it with DeviceHub's
  rotate button before the test runs.
- Half open and upright is the laptop pose: the system reports the fold, and a session docks, the
  picture above the fold and the input deck below. No launch argument is involved.
- To check a change of pose, leave animations enabled and launch with
  `-MiniBookScenario empty -MiniBookAutoConnect -MiniBookDiagnostics`.
  With the device half open like a book,
  rotate it into the laptop pose. The fitted demo should fill the width of the upper pane and
  keep its aspect ratio. Before tapping anything, check that `remote-display` still reports
  keyboard focus. Rotate back and check that the trackpad is across the hinge from the picture.
  The fold override and UI-test mode miss the animated handover between the two layouts.
- In that pose XCUITest's touches miss the controls they are aimed at. A click in DeviceHub's
  picture of the device is a touch, and lands where it is made.
- DeviceHub takes clicks only while this Mac's screen is unlocked, and offers System Events no
  elements to find its buttons by: a script has to click positions. Keep the display awake
  (`caffeinate -d`) for as long as a run needs DeviceHub.

### What simulators cannot do

- `simctl` cannot open or turn the iPhone Duo simulator, so
  `Scripts/screenshots.sh` captures only its outer display. `-MiniBookFoldOverride` lays the
  session out as the app expects the system to when the device is partly open; these screenshots
  say "Simulated fold" on screen and in their file names.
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

Run the MiniBook scheme from Xcode, or, with the device and a development profile in
[local settings](#local-settings), build, install and launch from a terminal:

```
.agents/skills/run-app/scripts/install-on-device.sh [device udid] [launch arguments…]
```

or by hand:

```
xcodebuild build -project MiniBook.xcodeproj -scheme MiniBook -destination 'id=<device udid>' \
    -derivedDataPath DerivedData-device CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=<team id> \
    CODE_SIGN_IDENTITY="Apple Development" MINIBOOK_PROVISIONING_PROFILE=<profile uuid> \
    MINIBOOK_WIDGETS_PROVISIONING_PROFILE=<widgets profile uuid>
xcrun devicectl device install app --device <device udid> DerivedData-device/Build/Products/Debug-iphoneos/MiniBook.app
xcrun devicectl device process launch --device <device udid> --terminate-existing world.sree.minibook
```

`xcrun devicectl list devices` lists the devices. Launching fails while the device is locked; the
install still succeeds. Launch arguments follow a `--`.

### Dev apps

A Dev app installs beside MiniBook, so a branch can be tried on a device without touching the app from
TestFlight or its saved computers:

```
Scripts/dev-build.sh archive [--label <what is being tried>]
Scripts/dev-build.sh list
Scripts/dev-build.sh release <slot>
```

There are four, MiniBook Dev to MiniBook Dev 4, each with its own icon colour, so several branches
can be installed at once. The colour is the default icon's: Both and Omarchy, chosen in Settings, look
as they do in MiniBook. The label, which is the branch's name unless given, decides which app a
build becomes: the same label updates the same app, and Settings → About shows it. Releasing a slot
when its work is finished lets another label use the app; the computers saved in it stay.

The archive in `Artifacts/dev` is unsigned. Export it with a development or ad hoc profile that covers
the device and the app ID it prints, `world.sree.minibook.dev` or `.dev2` to `.dev4`, and its widgets'
ID, the same with `.widgets` after it. A wildcard profile covers them all. A Dev app has no App Group,
so its widget and control find no computers; Siri and Shortcuts do. An ad hoc build with MiniBook's own app ID is no substitute: iOS refuses to
install it over a copy from TestFlight.

## Testing by hand

```
xcodebuild build-for-testing -project MiniBook.xcodeproj -scheme MiniBook \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath DerivedData ARCHS=arm64
Scripts/with-test-host.sh Scripts/add-test-computers.sh <simulator udid>…
```

installs the app on each simulator and adds the saved Mac, and the VNC server named by
`MINIBOOK_TEST_VNC_ADDRESS`, to its library through the app's own editor. The simulators are left
booted, ready to use.

### Launch arguments

| Argument | Effect |
|---|---|
| `-MiniBookScenario <name>` | Uses the simulated back end in the named scenario (`hp`, `standard`, `vnc`, `ssh`, `bad-password`, `host-key-changed`, `session-select`, `unreliable-network`, `omarchy`, `omarchy-new` (which does not know this device's SSH key yet), `omarchy-no-ssh` (which has SSH off until the third try), `omarchy-asleep` (whose screen goes black), `showcase`, …). For input tests, `controls` uses the same desktop in points as `hp` at 1× and two frames per second. See `ScenarioCatalog` in `Packages/MiniBookKit`. |
| `-MiniBookUITestMode` | A seeded library, a fixed clock and no animations. |
| `-MiniBookAutoConnect` | Opens the scenario's computer at launch. |
| `-MiniBookFoldOverride docked\|book\|open` | Lays a session out as on a partly open iPhone Duo. `open`, on an iPad, stands for one opened flat on its side, with an empty column at the trailing edge in full screen. |
| `-MiniBookAppearance light\|dark` | Forces the appearance (XCUITest does not apply the simulator's). |
| `-MiniBookClipboardMode explicit\|automatic\|off` | Overrides the clipboard setting. |
| `-MiniBookExternalMode mirror\|externalOnly\|dual` | Overrides the external display mode. |
| `-MiniBookWindowed` | Behaves as in a window smaller than the screen. |
| `-MiniBookThumbnails <folder>` | A JPEG in the folder named after a seeded computer (`Studio Mac.jpg`) is its thumbnail in the library. |
| `-MiniBookDiagnostics` | Puts what UI tests read (zoom, display size, input received) in the remote display's accessibility value, also against a real computer. Implied by `-MiniBookUITestMode`. |

## Live tests

Live tests connect to a real Mac. It needs Screen Sharing and Remote Login turned on, and the account
must be allowed to use Screen Sharing. [Test machines](test-machines.md) describes the Mac, the
second account, the desktop the drag tests expect and the VNC servers.

```
MINIBOOK_TEST_HOST=<mac> MINIBOOK_TEST_USER=<account> MINIBOOK_TEST_PASSWORD=<password> Scripts/test.sh --live
Scripts/live-ui-test.sh <simulator udid> testHighPerformance      # one live UI test; screenshots to Artifacts/screenshots/live/
Scripts/live-app-checks.sh <simulator udid> [test name…]          # UI tests that also check the Mac's side over SSH
```

Optional variables: `MINIBOOK_TEST_USER2` and `MINIBOOK_TEST_PASSWORD2` name a second account for
session select; `MINIBOOK_TEST_VNC_ADDRESS` (`host:port`) and `MINIBOOK_TEST_VNC_PASSWORD` name a
VNC server that is not a Mac.

A Mac serves High Performance to one viewer at a time on fixed UDP ports, so run only one live session
at a time: package tests, UI tests, `minibookctl` and the app all count. A High Performance test
that ends up in Standard usually means another session held the ports.

Live tests write to the Mac: files under `~/Downloads` and on the desktop, and its clipboard. The
clipboard test also replaces the clipboard of the Mac running the simulator.

`LiveSystemKeyCheck`, which records which of a MacBook's top-row keys act on the Mac (see the
protocol reference's [System keys](protocol/apple-screen-sharing.md#system-keys)), opens Mission
Control, Spotlight and the like and changes the volume and the display brightness for a moment, then
puts them back. It runs only when asked, with `MINIBOOK_SYSTEM_KEY_CHECK=1 … Scripts/test.sh --live
--filter LiveSystemKeyCheck`, one session per key, and writes its table and pictures of the Mac's
screen to `MINIBOOK_SYSTEM_KEY_RESULTS`. These choose what it does:

- `MINIBOOK_SYSTEM_KEYS=1,3` checks only those rows. The last rows are the More menu's actions,
  performed as the app performs them; App Exposé and Show Desktop need a window open on the Mac.
- `MINIBOOK_SYSTEM_KEY_MODE=high-performance` checks them on a virtual display in place of Standard,
  and `vnc` with the Mac as a plain VNC server.
- `MINIBOOK_SYSTEM_KEY_UNDO=0`, with one row, leaves what the key did, all but the volume and
  brightness. For a key judged by windows or Do Not Disturb (below), the table then says whether that
  is still there once the session has ended. It also sets a toggle back by hand after an interrupted
  run.

A shell to the Mac (`MINIBOOK_MAC_SHELL`) lets the Mac itself say whether a key acted, and the
table's "Judged by" column names what told:

- The volume and brightness keys go by that setting. Without a reading, as where a Mac reports no
  display brightness, they are not sent.
- Mission Control, App Exposé, Applications and Spotlight go by the Dock's and Spotlight's windows on
  the Mac's screen, and Show Desktop by the apps' windows too. A window becoming active isn't a
  change.
- Do Not Disturb goes by the Mac's own record of it, which needs "Allow full disk access for remote
  users" in its Remote Login settings.

The rest, and a key without a reading, go by the picture once it is still again. A screen that never
comes to rest makes the row "unknown", which fails a row that has to act, or has to do nothing. Key
codes need sealed input; without it they are not sent, and the table says why.

### Keeping credentials out of logs

Save a Mac's address, account and password in the login keychain once, then run commands through
`Scripts/with-test-host.sh`. It sets the variables above for that command only (and
`MINIBOOK_MAC_SHELL`, an SSH shell on the Mac), and replaces the three values with placeholders in
everything the command prints. UI tests log the text they type, passwords included, so this matters.

```
Scripts/set-test-host.sh studio                       # in your own terminal; asks for each value
Scripts/with-test-host.sh --profile studio Scripts/test.sh --live
Scripts/with-test-host.sh --profile studio Scripts/live-app-checks.sh <simulator udid> testHighPerformance
Scripts/set-test-host.sh --delete studio
```

## minibookctl

`Tools/minibookctl` drives the same back ends as the app from a terminal. Build it with
`swift build --product minibookctl`. Run `swift run minibookctl` without arguments for help.

```
swift run minibookctl probe <mac>
swift run minibookctl session <mac> --mode hp --stats --trace
swift run minibookctl session <mac> --mode hp --loss 1 --seed 7   # seeded packet loss
swift run minibookctl session <mac> --backend vnc
swift run minibookctl session <mac> --ssh --files
swift run minibookctl proxy <mac> --output DIR
```

`proxy` stands in for the Mac on `127.0.0.1:55900` and records, in plaintext, what Apple's Screen
Sharing.app and the Mac say to each other: open `vnc://<user>:<password>@127.0.0.1:55900` and click
Continue when Screen Sharing warns that it cannot verify the server.

`session --script` plays input such as `"key:cmd+space; text:Terminal; key:return; wait:1500"`. Every
step, including file drags, gestures and raw messages, is listed above `runInputScript` in
`Tools/minibookctl/Sources/minibookctl/Session.swift`.

- `--timeout` limits the whole run, not the connection attempt: keep it above `--seconds`.
- `--stats` ends with the pictures per second and the pauses over 100 ms. Compare those across several
  seeds, and only with something moving on the remote desktop.
- `proxy` prints every decrypted byte. Send its output to a file, and search `DIR/NN/log.txt` with
  `grep -a`; clipboard contents make it binary.
- A Mac ignores input for about 2 s after a login, so `session` holds scripted input until then.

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

[Build](../.github/workflows/build.yml) runs on pull requests, merge groups, pushes to `main` and
manual dispatches. A new commit cancels the previous run for that pull request. To build a branch
before opening a pull request, run Build manually on that branch.

Every run checks the delivery scripts without credentials, and that no check in the scripts the Macs
run is a bare `[[ ]]` or `(( ))`: their `/bin/bash` 3.2 does not stop `set -e` when one fails. For a
pull request, the workflow compares the proposed merge with the base branch to select the Mac jobs.

| Changes | Mac work |
| --- | --- |
| A draft pull request, whatever it changes | None, and `test` fails unless it only changes the files below |
| Only `Docs/`, `.agents/` or Markdown at the repository root | None |
| Only `App/` and any of the files above | Release archive |
| Any other file, or a run outside a pull request | Release archive, then all package tests |

The `test` check verifies that every selected job passed. When GitHub cancels a Mac job without
giving it a machine, [Restart unstarted jobs](../.github/workflows/restart.yml) runs the failed jobs
again: once for a pull request, and on `main` as
[TestFlight](testflight.md#resolve-a-blocked-build) describes. It leaves alone any run in which a job
started and failed, unless that is only a job that reports a lost one. The archive and the package
tests share one Mac job, so a pull request waits for one machine. The tests run as `Scripts/test.sh`
does locally. The archive job keeps the unsigned `MiniBook.xcarchive` zip for 30 days.

On `main`, a separate iPhone job compiles the UI tests, starts the simulator and runs them from
the build's `.xctestrun` file. It reports their results in the workflow summary. A manual run of
Build on a branch also runs this job, so a change to it can be measured before it reaches `main`;
only `main` can sign. The simulator's first boot slows the whole runner for several minutes, so it
starts after the build. The archive and iPhone jobs each keep an Xcode compilation cache, saved only
from `main`. It is keyed on content and carries over to a fresh checkout. If GitHub never starts the
iPhone job, [a local pass](testflight.md#when-github-has-no-mac-for-the-iphone-tests) can stand in for it.

Before a push to `main` starts any Mac job, `checks` asks GitHub whether `main` already has a newer
commit with a Build of its own. If it does, the run ends there: that commit could no longer reach
TestFlight, and the newer one's run covers it. If the newer commit has no Build, as with `[skip ci]`, or
GitHub can't tell, the run goes on. Manual runs always do.

`Scripts/sign-archive.sh` signs such an archive, or the zip of one, with the settings above:

```
gh run download <run id> -n MiniBook.xcarchive -D <folder>
Scripts/sign-archive.sh device <folder>/MiniBook.xcarchive.zip     # installs and launches on MINIBOOK_DEVICE
Scripts/sign-archive.sh upload <folder>/MiniBook.xcarchive.zip     # uploads to App Store Connect
Scripts/sign-archive.sh check device|upload                          # checks the settings only
```

Options (`--profile`, `--device`, `--key`, `--issuer`, `--key-id`) override `.env`. The Apple
Development or Apple Distribution certificate for the profile's team must be in the login keychain.
The script refuses a profile that has expired, is for another app or is of the wrong kind, and checks
the signed app's entitlements before installing or uploading it.

For [internal TestFlight delivery](testflight.md), GitHub chooses the build number and signs the
tested archive in the `apple-release` environment. GitHub's record of a run doesn't show a local
upload, so make one only from a run that can't upload by itself: a Build of `main` dispatched without
`testflight`. Agents follow the [release skill](../.agents/skills/release/SKILL.md).

### When GitHub has no Mac for a pull request

The repository's owner can do the archive job's work locally, while the job waits or after it was lost:

```sh
Scripts/record-local-pass.sh --pull-request <number>
```

It takes the proposed merge that the pull request's newest Build tests, checks that out afresh and makes
the unsigned archive, checks the string catalogs and, unless only the app changed, runs
`Scripts/test.sh`. Only if all of it passes does it put a status, `Archive (local)`, on that merge commit.
If Build's `test` job has already failed, it then starts that job alone again. It refuses forks, because
it runs the code as you, and drafts. Like Build, it needs a stable Xcode 27.1 or later.

`test` accepts the status only if GitHub's note on every attempt that started the archive job says that no
Mac took it, and the newest such status from the owner's own account is a success on the very commit the
run tests. A job that ran, or that someone or a newer commit cancelled, can't be replaced. Nor can a lost one
if the archive job took a Mac and didn't pass in another Build of the same head, such as before the pull
request was reopened. That includes a job someone cancelled partway, but not one stopped by a newer Build of
the same pull request. It takes a new commit to clear, and a new commit needs a new pass.
Pushes to `main` never accept one, because TestFlight gets the archive that GitHub made. To withdraw a
pass, record a newer status with the same context and another state.
