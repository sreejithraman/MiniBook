---
name: run-app
description: Build, launch or debug MiniBook on an assigned simulator or device, including crash and freeze investigation.
---

# Run MiniBook

Choose the host's supported build and device tools. Use an assigned simulator or a device the user
authorised. Keep other sessions intact. Never erase a device to clear application state.

## Simulated sessions

XcodeGen creates the project from `project.yml`. On a Mac, run `Scripts/bootstrap.sh` before the
first app build or after changing the project inputs. Keep concurrent builds in separate derived
data directories and avoid regenerating a project in use.

Use the [launch arguments](../../../Docs/testing.md#launch-arguments) to reach the state under test.
For example, `-MiniBookUITestMode -MiniBookScenario hp -MiniBookAutoConnect` opens a simulated
High Performance session with a seeded library. Omit auto-connect to inspect the library.
[Live testing](../live-testing/SKILL.md) covers real connections.

Check the build result before launching. Verify the intended screen or action in the installed
build. Release borrowed devices after use and leave other simulators running.

## Physical devices

Check local configuration with `Scripts/env.sh check MINIBOOK_DEVELOPMENT_PROFILE MINIBOOK_WIDGETS_DEVELOPMENT_PROFILE MINIBOOK_DEVICE`.
On a Mac, [install-on-device.sh](scripts/install-on-device.sh) builds, installs and launches using
that configuration. For an existing CI archive use the [signing instructions](../../../Docs/testing.md#continuous-integration-and-releases).

To let the owner try a branch on their own device, make a [Dev app](../../../Docs/testing.md#dev-apps)
with `Scripts/dev-build.sh`. MiniBook's own app ID from outside TestFlight cannot be installed over a
TestFlight copy, and deleting that copy loses the saved computers.

Use the authorised device and signing profile. Keep identifiers, signing material and local paths
private. Only the owner can unlock the device or approve trust. If the profile does not cover the
app and device, report the mismatch without changing the developer account.

## Crashes and freezes

Capture the triggering steps, OS, build and the first relevant crash frames or blocked thread.
A UIKit layout call made synchronously from a SwiftUI update can re-enter layout. A large
`EXC_RESOURCE` termination may indicate memory pressure. Compare against a plain system control
or a second runtime when the fault appears simulator-specific.

Reproduce on the closest available target, verify the fix in a fresh build and remove temporary
instrumentation. Distinguish observed behaviour from any device-specific gap.
