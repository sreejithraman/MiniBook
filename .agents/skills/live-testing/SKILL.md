---
name: live-testing
description: Run or diagnose Stagehand sessions against an authorised real Mac or VNC server. Use for live tests, remote desktop captures and stagehandctl connections.
---

# Test a live session

Confirm the intended host and allowed effects. [Live tests](../../../Docs/testing.md#live-tests)
can replace clipboards and write to the desktop or Downloads. Prefer a scripted peer for
reproduction when real server behaviour is irrelevant. A connection can wake a sleeping Mac.

## Protect the host and its data

- Use an existing authorised profile through `Scripts/with-test-host.sh [--profile NAME]`. Check
  local selection with `Scripts/env.sh check STAGEHAND_TEST_HOST_PROFILE`. The default profile is
  `default`. Use the host's approved secret flow for a missing credential. A person can provision
  the Mac keychain with `Scripts/set-test-host.sh`.
- Keep credentials and private addresses, logins and device details out of chat, logs and Git.
  Never read keychain values directly or search old logs for secrets.
- The wrapper filters command output for the configured host. It cannot scrub other hosts or files.
  Inspect logs through the wrapper, keep raw captures private and sanitise derived fixtures,
  including compressed data, before sharing.
- Keep privileged changes and access to other machines outside the run unless explicitly authorised.
  Leave the user's apps and windows alone. Restore settings and remove only files created by your
  test. Report side effects such as clipboard changes.

## Run and verify

The High Performance viewer and UDP ports are exclusive. Use the session lock around a real
viewer, including UI tests and proxy captures. For example, on a Mac with an authorised profile,

```
.agents/skills/live-testing/scripts/one-session.sh Scripts/with-test-host.sh Scripts/test.sh --live
```

Give `stagehandctl` a timeout. Monitor long runs. Swift Testing can buffer its output, so check
process activity and host health before diagnosing a hang. Keep the host available for other users.

On macOS 15 the Screen Sharing daemon can hang. Run
`Scripts/with-test-host.sh .agents/skills/live-testing/scripts/watch-mac.sh <pid>` alongside
the test. Check `scripts/mac-health.sh` through the wrapper after experimental sessions. If the
daemon fails, stop the test and report the [recovery procedure](../../../Docs/test-machines.md#macos-15).

Check the result on the host. For unexpected Standard fallback, check port ownership and load.
For failed drag, login or session-selection tests, compare the desktop layout, account permissions
and console state with the [test setup](../../../Docs/test-machines.md). Confirm the actual session
mode and report any behaviour you could not verify.
